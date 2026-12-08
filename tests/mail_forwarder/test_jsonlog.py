"""JSON logging honours LOG_LEVEL and ignores a level it does not recognise."""

import io
import json
import logging

import pytest

from jsonlog import configure, metric


@pytest.fixture
def stream(monkeypatch):
    monkeypatch.delenv("LOG_LEVEL", raising=False)
    out = io.StringIO()
    yield out
    logging.getLogger().handlers.clear()


def test_info_is_the_default_level(stream):
    configure("mail-forwarder", stream=stream)
    metric("mail.forward", status="ok")
    [line] = [json.loads(item) for item in stream.getvalue().splitlines()]
    assert line["event"] == "metric"
    assert line["status"] == "ok"


def test_log_level_hides_quieter_records(stream, monkeypatch):
    monkeypatch.setenv("LOG_LEVEL", "error")
    configure("mail-forwarder", stream=stream)
    metric("mail.forward", status="ok")
    logging.getLogger("mail").error("forwarding failed")
    text = stream.getvalue()
    assert "mail.forward" not in text
    assert "forwarding failed" in text


def test_an_unrecognised_log_level_stays_at_info(stream, monkeypatch):
    monkeypatch.setenv("LOG_LEVEL", "loud")
    configure("mail-forwarder", stream=stream)
    metric("mail.forward", status="ok")
    assert "mail.forward" in stream.getvalue()
