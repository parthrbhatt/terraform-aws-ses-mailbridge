"""The mail forwarder's Lambda entrypoint, invoked by an SES receipt rule after the rule's S3
action has stored the raw message under `inbound/<local part>/`.

It reads the message, rewrites it (`mail_forwarder.message`) and sends it from that mailbox
to the address in `MAILBOXES`. A recipient that is not in the map is not forwarded. A message
SES marked as spam or a virus stays in the bucket and is not sent.

Environment: `MAIL_BUCKET`, `MAIL_PREFIX`, `MAIL_DOMAIN`, `MAILBOXES` (JSON object of local
part to forward address), `FORWARD_SENDER_NAME`, `LOG_LEVEL`. `SEND_RAW_EMAIL_LIMIT` is an
optional byte cap (default 10 MiB, the SES SendRawEmail limit) and is not set by the module.
"""

import json
import os
import re
from collections.abc import Mapping
from typing import Any

from clock import Clock, SystemClock
from jsonlog import configure, get_logger, metric, request_context
from lambdahost import AwsClients, ConfigError, setting
from mail_forwarder.message import rewrite

SERVICE = "mail-forwarder"
log = get_logger("mail")

MESSAGE_ID = re.compile(r"^[A-Za-z0-9-]{1,128}$")
LOCAL_PART = re.compile(r"^[a-z0-9][a-z0-9.-]{0,31}$")
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
FAILED = "FAIL"
SEND_RAW_EMAIL_LIMIT_BYTES = 10 * 1024 * 1024


def _send_limit(environ: Mapping[str, str]) -> int:
    raw = str(environ.get("SEND_RAW_EMAIL_LIMIT", "")).strip()
    if raw == "":
        return SEND_RAW_EMAIL_LIMIT_BYTES
    try:
        value = int(raw)
    except ValueError:
        return SEND_RAW_EMAIL_LIMIT_BYTES
    if value <= 0:
        return SEND_RAW_EMAIL_LIMIT_BYTES
    return value


def _mailboxes(raw: str) -> dict[str, str]:
    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError as error:
        raise ConfigError("MAILBOXES is not JSON") from error
    if not isinstance(parsed, dict) or not parsed:
        raise ConfigError("MAILBOXES must map at least one mailbox")
    mailboxes: dict[str, str] = {}
    for local, address in parsed.items():
        key = str(local).strip().lower()
        if (
            not LOCAL_PART.fullmatch(key)
            or not isinstance(address, str)
            or not EMAIL.fullmatch(address.strip())
        ):
            raise ConfigError("MAILBOXES has an unusable mailbox")
        mailboxes[key] = address.strip()
    return mailboxes


class Forwarder:
    def __init__(
        self, environ: Mapping[str, str], aws: AwsClients, *, clock: Clock | None = None
    ) -> None:
        self._bucket = setting(environ, "MAIL_BUCKET")
        self._prefix = environ.get("MAIL_PREFIX", "")
        self._domain = setting(environ, "MAIL_DOMAIN").strip().lower()
        self._mailboxes = _mailboxes(setting(environ, "MAILBOXES"))
        self._sender_name = setting(environ, "FORWARD_SENDER_NAME")
        self._limit = _send_limit(environ)
        self._sent: set[tuple[str, str]] = set()
        self._aws = aws
        self._clock = clock or SystemClock()

    def _targets(self, receipt: Mapping[str, Any]) -> list[tuple[str, str]]:
        recipients = receipt.get("recipients") or []
        if not isinstance(recipients, list):
            return []
        targets: list[tuple[str, str]] = []
        seen: set[str] = set()
        for recipient in recipients:
            local, separator, host = str(recipient).strip().lower().partition("@")
            if (
                separator != "@"
                or host != self._domain
                or local not in self._mailboxes
                or local in seen
            ):
                continue
            seen.add(local)
            targets.append((local, self._mailboxes[local]))
        return targets

    def _forward(self, record: Mapping[str, Any]) -> str:
        ses = record.get("ses") or {}
        message_id = str((ses.get("mail") or {}).get("messageId", ""))
        if not MESSAGE_ID.fullmatch(message_id):
            raise ValueError("the event has no usable message id")
        receipt = ses.get("receipt") or {}
        verdicts = (receipt.get("spamVerdict") or {}, receipt.get("virusVerdict") or {})
        if any(verdict.get("status") == FAILED for verdict in verdicts):
            return "dropped"
        targets = self._targets(receipt)
        if not targets:
            return "refused"
        sent = False
        skipped = False
        failures: list[Exception] = []
        for local, forward_to in targets:
            if (message_id, local) in self._sent:
                sent = True
                continue
            try:
                if self._deliver(message_id, local, forward_to):
                    self._sent.add((message_id, local))
                    sent = True
                else:
                    skipped = True
            except Exception as error:
                log.error(
                    "forwarding failed",
                    event="forward_target_failed",
                    message_id=message_id,
                    local=local,
                    error_type=type(error).__name__,
                )
                failures.append(error)
        if failures:
            raise failures[0]
        if sent:
            return "ok"
        if skipped:
            return "skipped"
        return "ok"

    def _deliver(self, message_id: str, local: str, forward_to: str) -> bool:
        sender = f"{local}@{self._domain}"
        stored = self._aws.client("s3").get_object(
            Bucket=self._bucket, Key=f"{self._prefix}{local}/{message_id}"
        )
        length = stored.get("ContentLength")
        if length is not None and int(length) > self._limit:
            log.warning(
                "message is too large to forward",
                event="forward_too_large",
                message_id=message_id,
                local=local,
                content_length=int(length),
                limit=self._limit,
            )
            return False
        raw = stored["Body"].read()
        if length is None and len(raw) > self._limit:
            log.warning(
                "message is too large to forward",
                event="forward_too_large",
                message_id=message_id,
                local=local,
                content_length=len(raw),
                limit=self._limit,
            )
            return False
        forwarded = rewrite(raw, sender=sender, sender_name=self._sender_name)
        self._aws.client("ses").send_raw_email(
            Source=sender, Destinations=[forward_to], RawMessage={"Data": forwarded}
        )
        return True

    def __call__(self, event: Mapping[str, Any] | None) -> dict[str, Any]:
        statuses: list[str] = []
        for record in (event or {}).get("Records") or []:
            started = self._clock.now()
            status = "error"
            try:
                status = self._forward(record)
            except Exception:
                log.error("forwarding failed", event="forward_failed", exc_info=True)
                raise
            finally:
                statuses.append(status)
                metric(
                    "mail.forward",
                    who=None,
                    channel="job",
                    latency_ms=int((self._clock.now() - started).total_seconds() * 1000),
                    status=status,
                )
        return {"statuses": statuses}


_forwarder: Forwarder | None = None


def handler(event: Mapping[str, Any] | None, context: Any) -> dict[str, Any]:
    global _forwarder
    if _forwarder is None:
        configure(SERVICE)
        try:
            _forwarder = Forwarder(os.environ, AwsClients())
        except Exception:
            log.error("forwarder configuration failed", event="config_failed", exc_info=True)
            raise
    with request_context(getattr(context, "aws_request_id", None) or "NA"):
        return _forwarder(event)
