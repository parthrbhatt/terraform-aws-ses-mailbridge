"""Small settings and AWS client helpers for the forwarder."""

from collections.abc import Mapping
from typing import Any


class ConfigError(Exception):
    """A required setting is missing or unusable."""


def setting(environ: Mapping[str, str], name: str) -> str:
    if name not in environ or not isinstance(environ[name], str) or environ[name].strip() == "":
        raise ConfigError(f"{name} is required")
    return environ[name]


class AwsClients:
    def __init__(self) -> None:
        self._clients: dict[str, Any] = {}

    def client(self, service: str) -> Any:
        if service not in self._clients:
            import boto3

            self._clients[service] = boto3.client(service)
        return self._clients[service]
