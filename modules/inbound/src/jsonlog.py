"""JSON logs for the forwarder: one object per line on stdout, unless a stream is given."""

import contextvars
import json
import logging
import os
import sys
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any, TextIO

_service: contextvars.ContextVar[str | None] = contextvars.ContextVar("service", default=None)
_request_id: contextvars.ContextVar[str | None] = contextvars.ContextVar("request_id", default=None)

_FIELDS = (
    "what",
    "status",
    "who",
    "channel",
    "latency_ms",
    "message_id",
    "local",
    "content_length",
    "limit",
    "error_type",
)

_LEVELS = {
    "DEBUG": logging.DEBUG,
    "INFO": logging.INFO,
    "WARNING": logging.WARNING,
    "ERROR": logging.ERROR,
    "CRITICAL": logging.CRITICAL,
}


class _Formatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "event": getattr(record, "event", "log"),
            "message": record.getMessage(),
        }
        service = _service.get()
        if service is not None:
            payload["service"] = service
        request_id = _request_id.get()
        if request_id is not None:
            payload["request_id"] = request_id
        for key in _FIELDS:
            if hasattr(record, key):
                payload[key] = getattr(record, key)
        if record.exc_info:
            payload["error"] = self.formatException(record.exc_info).splitlines()[-1]
        return json.dumps(payload, default=str)


def configure(service: str, *, stream: TextIO | None = None) -> None:
    _service.set(service)
    level_name = str(os.environ.get("LOG_LEVEL", "INFO")).strip().upper()
    root = logging.getLogger()
    root.handlers.clear()
    root.setLevel(_LEVELS.get(level_name, logging.INFO))
    handler = logging.StreamHandler(stream if stream is not None else sys.stdout)
    handler.setFormatter(_Formatter())
    root.addHandler(handler)


class _Logger:
    def __init__(self, logger: logging.Logger) -> None:
        self._logger = logger

    def warning(self, message: str, *, event: str | None = None, **fields: Any) -> None:
        self._logger.warning(message, extra={"event": event or "log", **fields})

    def error(self, message: str, *, event: str | None = None, exc_info: bool = False, **fields: Any) -> None:
        self._logger.error(message, exc_info=exc_info, extra={"event": event or "log", **fields})


def get_logger(name: str) -> _Logger:
    return _Logger(logging.getLogger(name))


def metric(what: str, **fields: Any) -> None:
    logging.getLogger("metric").info(what, extra={"event": "metric", "what": what, **fields})


@contextmanager
def request_context(request_id: str | None) -> Iterator[None]:
    token = _request_id.set(request_id or "NA")
    try:
        yield
    finally:
        _request_id.reset(token)
