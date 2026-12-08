"""Rewriting a received message so SES will send it on from the domain's own address."""

import contextlib
import email
from email.header import decode_header, make_header
from email.message import Message
from email.utils import formataddr, getaddresses

STRIPPED_HEADERS = (
    "Return-Path",
    "Sender",
    "Message-ID",
    "DKIM-Signature",
    "Domainkey-Signature",
    "ARC-Seal",
    "ARC-Message-Signature",
    "ARC-Authentication-Results",
)


def _display_name(from_header: str) -> str:
    addresses = getaddresses([from_header])
    name, address = addresses[0] if addresses else ("", "")
    if name:
        with contextlib.suppress(UnicodeDecodeError, LookupError, ValueError):
            name = str(make_header(decode_header(name)))
    return " ".join((name or address).split())


def rewrite(raw: bytes, *, sender: str, sender_name: str) -> bytes:
    """The message from `sender`, named after the original sender, with replies going back to
    them. Headers SES refuses or that no longer verify are removed."""
    message: Message = email.message_from_bytes(raw)
    original_from = str(message.get("From", ""))
    for header in STRIPPED_HEADERS:
        del message[header]

    name = _display_name(original_from)
    del message["From"]
    message["From"] = formataddr(
        (f"{name} via {sender_name}" if name else sender_name, sender), charset="utf-8"
    )
    if message.get("Reply-To") is None and original_from:
        message["Reply-To"] = original_from
    return message.as_bytes(policy=message.policy.clone(linesep="\r\n"))
