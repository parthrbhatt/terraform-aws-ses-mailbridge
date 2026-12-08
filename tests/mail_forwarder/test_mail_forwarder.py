"""The mail forwarder: header rewrite and the stored message sent on with SES, on mock clients."""

import email
import io
import json
import logging
from typing import Any

import pytest

from clock import MockClock
from jsonlog import configure
from lambdahost import ConfigError
from mail_forwarder.handler import Forwarder
from mail_forwarder.message import rewrite

DOMAIN = "example.org"
SENDER = f"hello@{DOMAIN}"
SUPPORT = f"support@{DOMAIN}"
FORWARD_TO = "owner@example.com"
SUPPORT_TO = "desk@example.com"
ENV = {
    "MAIL_BUCKET": "mail-bucket-placeholder",
    "MAIL_PREFIX": "inbound/",
    "MAIL_DOMAIN": DOMAIN,
    "MAILBOXES": json.dumps({"hello": FORWARD_TO, "support": SUPPORT_TO}),
    "FORWARD_SENDER_NAME": "Example",
}


def message(*headers: str, body: str = "Hello there.\r\n") -> bytes:
    return ("\r\n".join([*headers, "", body])).encode()


PLAIN = message(
    "Return-Path: <jane@example.net>",
    "Received: from mx.example.net by inbound-smtp.example.com",
    "DKIM-Signature: v=1; a=rsa-sha256; d=example.net; s=s1; b=abc",
    "Message-ID: <1@example.net>",
    "Sender: list@example.net",
    "From: jane@example.net",
    "To: hello@example.org",
    "Subject: Hi",
    "Content-Type: text/plain; charset=utf-8",
)


def parsed(raw: bytes) -> email.message.Message:
    return email.message_from_bytes(raw)


def test_a_plain_from_becomes_the_name_on_the_domain_address():
    out = parsed(rewrite(PLAIN, sender=SENDER, sender_name="Example"))
    assert out.get_all("From") == ['"jane@example.net via Example" <hello@example.org>']
    assert out["Reply-To"] == "jane@example.net"


def test_a_display_name_is_kept():
    raw = message('From: "Jane Doe" <jane@example.net>', "To: hello@example.org", "Subject: Hi")
    out = parsed(rewrite(raw, sender=SENDER, sender_name="Example"))
    assert out["From"] == "Jane Doe via Example <hello@example.org>"
    assert out["Reply-To"] == '"Jane Doe" <jane@example.net>'


def test_an_encoded_display_name_is_decoded_then_encoded_again():
    raw = message("From: =?utf-8?b?SsO2cmc=?= <jorg@example.net>", "Subject: Hi")
    out = parsed(rewrite(raw, sender=SENDER, sender_name="Example"))
    name, address = email.utils.parseaddr(out["From"])
    decoded = str(email.header.make_header(email.header.decode_header(name)))
    assert (decoded, address) == ("Jörg via Example", SENDER)


def test_an_existing_reply_to_is_kept():
    raw = message(
        "From: Jane <jane@example.net>",
        "Reply-To: support@example.net",
        "Subject: Hi",
    )
    out = parsed(rewrite(raw, sender=SENDER, sender_name="Example"))
    assert out.get_all("Reply-To") == ["support@example.net"]


def test_headers_ses_refuses_are_removed_and_the_rest_kept():
    out = parsed(rewrite(PLAIN, sender=SENDER, sender_name="Example"))
    for header in ("Return-Path", "Sender", "Message-ID", "DKIM-Signature"):
        assert out[header] is None
    assert out["To"] == "hello@example.org"
    assert out["Subject"] == "Hi"
    assert out["Received"].startswith("from mx.example.net")
    assert out.get_payload() == "Hello there.\r\n"


def test_a_message_without_from_is_sent_as_the_sender_name():
    out = parsed(rewrite(message("Subject: Hi"), sender=SENDER, sender_name="Example"))
    assert out["From"] == f"Example <{SENDER}>"
    assert out["Reply-To"] is None


def test_a_multipart_body_is_unchanged():
    raw = message(
        "From: jane@example.net",
        "MIME-Version: 1.0",
        'Content-Type: multipart/mixed; boundary="b1"',
        body="--b1\r\nContent-Type: text/plain\r\n\r\nPart one.\r\n--b1--\r\n",
    )
    out = rewrite(raw, sender=SENDER, sender_name="Example")
    assert out.endswith(b"--b1\r\nContent-Type: text/plain\r\n\r\nPart one.\r\n--b1--\r\n")


class MockBody:
    def __init__(self, data: bytes) -> None:
        self._data = data

    def read(self) -> bytes:
        return self._data


class MockS3:
    def __init__(
        self,
        objects: dict[tuple[str, str], bytes],
        lengths: dict[tuple[str, str], int] | None = None,
    ) -> None:
        self.objects = objects
        self.lengths = lengths or {}
        self.reads: list[tuple[str, str]] = []

    def get_object(self, *, Bucket: str, Key: str) -> dict[str, Any]:
        self.reads.append((Bucket, Key))
        data = self.objects[(Bucket, Key)]
        return {"Body": MockBody(data), "ContentLength": self.lengths.get((Bucket, Key), len(data))}


class MockSes:
    def __init__(self, fail_sources: set[str] | None = None) -> None:
        self.fail_sources = fail_sources if fail_sources is not None else set()
        self.sent: list[dict[str, Any]] = []

    def send_raw_email(self, **request: Any) -> dict[str, str]:
        if request["Source"] in self.fail_sources:
            raise RuntimeError("ses down")
        self.sent.append(request)
        return {"MessageId": "sent-1"}


class MockAws:
    def __init__(self, s3: MockS3, ses: MockSes) -> None:
        self._clients = {"s3": s3, "ses": ses}

    def client(self, service: str) -> Any:
        return self._clients[service]


def ses_event(
    message_id: str = "abc123",
    spam: str = "PASS",
    virus: str = "PASS",
    recipients: list[str] | None = None,
) -> dict:
    return {
        "Records": [
            {
                "eventSource": "aws:ses",
                "ses": {
                    "mail": {"messageId": message_id, "source": "jane@example.net"},
                    "receipt": {
                        "recipients": [SENDER] if recipients is None else recipients,
                        "spamVerdict": {"status": spam},
                        "virusVerdict": {"status": virus},
                    },
                },
            }
        ]
    }


@pytest.fixture
def stream():
    out = io.StringIO()
    configure("mail-forwarder", stream=out)
    yield out
    logging.getLogger().handlers.clear()


def stored(*local_parts: str) -> dict[tuple[str, str], bytes]:
    return {("mail-bucket-placeholder", f"inbound/{local}/abc123"): PLAIN for local in local_parts}


def forwarder(
    mailboxes: dict[str, str] | None = None, *, local_parts: tuple[str, ...] = ("hello",)
) -> tuple[Forwarder, MockS3, MockSes]:
    s3 = MockS3(stored(*local_parts))
    ses = MockSes()
    environ = ENV if mailboxes is None else {**ENV, "MAILBOXES": json.dumps(mailboxes)}
    return Forwarder(environ, MockAws(s3, ses), clock=MockClock()), s3, ses


def test_the_stored_message_is_sent_to_the_forward_address(stream):
    forward, s3, ses = forwarder()
    assert forward(ses_event()) == {"statuses": ["ok"]}
    assert s3.reads == [("mail-bucket-placeholder", "inbound/hello/abc123")]
    [sent] = ses.sent
    assert sent["Source"] == SENDER
    assert sent["Destinations"] == [FORWARD_TO]
    rewritten = parsed(sent["RawMessage"]["Data"])
    assert rewritten["From"].endswith(f"<{SENDER}>")
    assert rewritten["Reply-To"] == "jane@example.net"


def test_another_mailbox_is_forwarded_from_itself(stream):
    forward, s3, ses = forwarder(local_parts=("hello", "support"))
    assert forward(ses_event(recipients=["Support@Example.org"])) == {"statuses": ["ok"]}
    assert s3.reads == [("mail-bucket-placeholder", "inbound/support/abc123")]
    [sent] = ses.sent
    assert sent["Source"] == SUPPORT
    assert sent["Destinations"] == [SUPPORT_TO]
    assert parsed(sent["RawMessage"]["Data"])["Reply-To"] == "jane@example.net"


def test_mailboxes_that_share_a_forward_address_still_send_from_themselves(stream):
    forward, _, ses = forwarder(
        {"hello": FORWARD_TO, "support": FORWARD_TO}, local_parts=("hello", "support")
    )
    assert forward(ses_event(recipients=[SUPPORT, SENDER])) == {"statuses": ["ok"]}
    assert [(sent["Source"], sent["Destinations"]) for sent in ses.sent] == [
        (SUPPORT, [FORWARD_TO]),
        (SENDER, [FORWARD_TO]),
    ]


def test_a_recipient_outside_the_map_is_refused(stream):
    forward, s3, ses = forwarder()
    assert forward(ses_event(recipients=["stranger@example.org"])) == {"statuses": ["refused"]}
    assert forward(ses_event(recipients=["hello@other.example"])) == {"statuses": ["refused"]}
    assert forward(ses_event(recipients=[])) == {"statuses": ["refused"]}
    assert s3.reads == []
    assert ses.sent == []
    lines = [json.loads(line) for line in stream.getvalue().splitlines()]
    assert [line["status"] for line in lines if line["event"] == "metric"] == ["refused"] * 3
    assert "stranger@example.org" not in stream.getvalue()


def test_an_unknown_recipient_is_ignored_when_another_matches(stream):
    forward, s3, ses = forwarder(local_parts=("hello", "support"))
    assert forward(ses_event(recipients=["nope@example.net", SENDER])) == {"statuses": ["ok"]}
    assert s3.reads == [("mail-bucket-placeholder", "inbound/hello/abc123")]
    assert [sent["Source"] for sent in ses.sent] == [SENDER]


@pytest.mark.parametrize(
    "raw",
    [
        "[]",
        "{}",
        "not-json",
        json.dumps({"../x": FORWARD_TO}),
        json.dumps({"hello": "not-an-email"}),
    ],
)
def test_an_unusable_mailbox_map_is_refused(raw):
    with pytest.raises(ConfigError):
        Forwarder({**ENV, "MAILBOXES": raw}, MockAws(MockS3({}), MockSes()), clock=MockClock())


@pytest.mark.parametrize(("spam", "virus"), [("FAIL", "PASS"), ("PASS", "FAIL")])
def test_spam_and_viruses_stay_in_the_bucket(stream, spam, virus):
    forward, s3, ses = forwarder()
    assert forward(ses_event(spam=spam, virus=virus)) == {"statuses": ["dropped"]}
    assert s3.reads == []
    assert ses.sent == []


@pytest.mark.parametrize("message_id", ["", "../other", "a/b"])
def test_a_message_id_that_is_not_a_plain_name_is_refused(stream, message_id):
    forward, s3, ses = forwarder()
    with pytest.raises(ValueError):
        forward(ses_event(message_id=message_id))
    assert s3.reads == []
    assert ses.sent == []


def test_logs_carry_no_addresses_or_content(stream):
    forward, _, _ = forwarder()
    forward(ses_event())
    lines = [json.loads(line) for line in stream.getvalue().splitlines()]
    assert [line["what"] for line in lines if line["event"] == "metric"] == ["mail.forward"]
    text = stream.getvalue()
    for value in ("example.net", "example.org", FORWARD_TO, SUPPORT_TO, "Hello there", "Subject"):
        assert value not in text


def test_one_failed_target_is_retried_without_resending_the_other(stream):
    s3 = MockS3(stored("hello", "support"))
    ses = MockSes(fail_sources={SUPPORT})
    forward = Forwarder(ENV, MockAws(s3, ses), clock=MockClock())
    event = ses_event(recipients=[SENDER, SUPPORT])
    with pytest.raises(RuntimeError, match="ses down"):
        forward(event)
    assert [sent["Source"] for sent in ses.sent] == [SENDER]
    assert s3.reads == [
        ("mail-bucket-placeholder", "inbound/hello/abc123"),
        ("mail-bucket-placeholder", "inbound/support/abc123"),
    ]
    lines = [json.loads(line) for line in stream.getvalue().splitlines()]
    failed = [line for line in lines if line["event"] == "forward_target_failed"]
    assert [(line["local"], line["message_id"], line["error_type"]) for line in failed] == [
        ("support", "abc123", "RuntimeError")
    ]
    text = stream.getvalue()
    for value in (FORWARD_TO, SUPPORT_TO, "Hello there"):
        assert value not in text

    with pytest.raises(RuntimeError, match="ses down"):
        forward(event)
    assert [sent["Source"] for sent in ses.sent] == [SENDER]
    assert s3.reads[-1] == ("mail-bucket-placeholder", "inbound/support/abc123")
    assert s3.reads.count(("mail-bucket-placeholder", "inbound/hello/abc123")) == 1

    ses.fail_sources.clear()
    assert forward(event) == {"statuses": ["ok"]}
    assert [sent["Source"] for sent in ses.sent] == [SENDER, SUPPORT]


def test_a_cold_start_configuration_error_is_logged_then_raised(monkeypatch, capsys):
    import mail_forwarder.handler as forwarder_module

    forwarder_module._forwarder = None
    monkeypatch.setattr(forwarder_module.os, "environ", {})
    with pytest.raises(ConfigError):
        forwarder_module.handler({}, None)
    lines = [json.loads(line) for line in capsys.readouterr().out.splitlines()]
    assert [line["event"] for line in lines if line["event"] == "config_failed"] == ["config_failed"]
    forwarder_module._forwarder = None
    logging.getLogger().handlers.clear()


def test_a_message_over_the_ses_limit_is_skipped(stream):
    key = ("mail-bucket-placeholder", "inbound/hello/abc123")
    s3 = MockS3({key: PLAIN}, lengths={key: 10 * 1024 * 1024 + 1})
    ses = MockSes()
    forward = Forwarder(ENV, MockAws(s3, ses), clock=MockClock())
    assert forward(ses_event()) == {"statuses": ["skipped"]}
    assert ses.sent == []
    lines = [json.loads(line) for line in stream.getvalue().splitlines()]
    [warning] = [line for line in lines if line["event"] == "forward_too_large"]
    assert warning["local"] == "hello"
    assert warning["message_id"] == "abc123"
    assert warning["content_length"] == 10 * 1024 * 1024 + 1
    assert warning["limit"] == 10 * 1024 * 1024
    assert FORWARD_TO not in stream.getvalue()
    assert "Hello there" not in stream.getvalue()
