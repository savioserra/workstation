"""Hindsight client: the tenant key and the memory API.

Tenant auth: a key is minted from the tenant secret and must match a live
row in ``tenancy.keys``; the key selects the tenant's schema.

    tk1.<tenant_id>.<generation>.<base64url_nopad(HMAC-SHA256(secret, msg))>
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import urllib.error
import urllib.request

VERSION = "tk1"


def mint(secret: str, tenant_id: str, generation: int = 1) -> str:
    message = f"{VERSION}.{tenant_id}.{generation}"
    digest = hmac.new(secret.encode(), message.encode(), hashlib.sha256).digest()
    signature = base64.urlsafe_b64encode(digest).rstrip(b"=").decode()
    return f"{message}.{signature}"


class HindsightError(RuntimeError):
    pass


class Hindsight:
    def __init__(self, base_url: str, key: str, bank_id: str, timeout: float = 120.0):
        self.base_url = base_url.rstrip("/")
        self.key = key
        self.bank_id = bank_id
        self.timeout = timeout

    def _request(self, method: str, path: str, payload=None):
        url = f"{self.base_url}{path}"
        data = None if payload is None else json.dumps(payload).encode()
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("Authorization", f"Bearer {self.key}")
        if data is not None:
            request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                body = response.read()
                return response.status, (json.loads(body) if body else None)
        except urllib.error.HTTPError as exc:
            detail = exc.read()[:400].decode("utf-8", "replace")
            raise HindsightError(f"{method} {path} -> {exc.code}: {detail}") from None
        except urllib.error.URLError as exc:
            raise HindsightError(f"{method} {path} -> {exc.reason}") from None

    def banks(self):
        status, body = self._request("GET", "/v1/default/banks")
        return body.get("banks", []) if isinstance(body, dict) else []

    def ensure_bank(self, background: str = ""):
        return self._request("PUT", f"/v1/default/banks/{self.bank_id}", {"background": background})

    def retain(self, items: list[dict], async_: bool = False):
        """The batch retain: ``document_id`` rides the item, not the body."""
        payload = {"items": items}
        if async_:
            payload["async"] = True
        status, body = self._request("POST", f"/v1/default/banks/{self.bank_id}/memories", payload)
        return body

    def retain_file(self, path: str, document_id: str | None = None, filename: str | None = None):
        """The asset path: multipart /files/retain (files + a JSON request string)."""
        request = {"bank_id": self.bank_id}
        if document_id:
            request["document_id"] = document_id
        boundary = "----hindsight-boundary"
        with open(path, "rb") as handle:
            blob = handle.read()
        parts = [
            f"--{boundary}\r\n".encode(),
            b'Content-Disposition: form-data; name="request"\r\n\r\n',
            json.dumps(request).encode(),
            b"\r\n",
            f"--{boundary}\r\n".encode(),
            f'Content-Disposition: form-data; name="files"; filename="{filename or os.path.basename(path)}"\r\n'.encode(),
            b"Content-Type: application/octet-stream\r\n\r\n",
            blob,
            f"\r\n--{boundary}--\r\n".encode(),
        ]
        request_obj = urllib.request.Request(
            f"{self.base_url}/v1/default/banks/{self.bank_id}/files/retain",
            data=b"".join(parts), method="POST")
        request_obj.add_header("Authorization", f"Bearer {self.key}")
        request_obj.add_header("Content-Type", f"multipart/form-data; boundary={boundary}")
        try:
            with urllib.request.urlopen(request_obj, timeout=self.timeout) as response:
                raw = response.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            raise HindsightError(
                f"files/retain -> {exc.code}: {exc.read()[:300].decode('utf-8', 'replace')}") from None

    def recall(self, query: str, types: list[str] | None = None, max_tokens: int = 2048):
        payload = {"query": query, "max_tokens": max_tokens}
        if types:
            payload["types"] = types
        status, body = self._request("POST", f"/v1/default/banks/{self.bank_id}/memories/recall", payload)
        return body

    def reflect(self, query: str, budget: str = "low", context: str | None = None,
                response_schema: dict | None = None, include_facts: bool = True):
        payload = {"query": query, "budget": budget, "include_facts": include_facts}
        if context:
            payload["context"] = context
        if response_schema:
            payload["response_schema"] = response_schema
        status, body = self._request("POST", f"/v1/default/banks/{self.bank_id}/reflect", payload)
        return body

    def documents(self):
        status, body = self._request("GET", f"/v1/default/banks/{self.bank_id}/documents")
        return body
