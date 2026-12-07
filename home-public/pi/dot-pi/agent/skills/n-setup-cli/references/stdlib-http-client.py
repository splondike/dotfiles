import os
import json
import urllib.parse
import urllib.request
from typing import Any, Dict, List, Optional


class HttpError(RuntimeError):
    def __init__(self, message, response):
        super().__init__(message)
        self.response = response


class HttpResponse:
    def __init__(self, body, headers=None, status_code=200):
        self.status_code = status_code
        self.body = body
        self.headers = headers if headers is not None else {}

    def json(self):
        return json.loads(self.body)


class ApiClient:
    OAUTH_TOKEN_ENDPOINT = "https://myapi/oauth/token"

    def __init__(self, client_id, client_secret, endpoint, requestor=None):
        self.client_id = client_id
        self.client_secret = client_secret
        self.endpoint = endpoint

        self.access_token = None

        # Allow tests to inject a mocked requests client
        self.requestor = requestor if requestor else self._default_requestor

    def _api_request(self, method, path, body=None, timeout=120, allow_token_retry=True):
        self._login_if_needed()

        resp = self.requestor(
            method,
            f"{self.endpoint}{path}",
            headers={
                "Authorization": f"Bearer {self.access_token}"
            },
            json_data=body,
            timeout=timeout
        )
        if resp.status_code == 401 and allow_token_retry:
            # If our token has expired, then allow a given
            # request to try reloading the token once.
            self.access_token = None
            self._login_if_needed()
            return self._api_request(
                method,
                path,
                body=body,
                timeout=timeout,
                allow_token_retry=False
            )
        elif resp.status_code < 200 or resp.status_code > 299:
            raise HttpError(
                f"Error response {resp.status_code}: {resp.body}",
                resp
            )

        return resp

    def _login_if_needed(self):
        if self.access_token:
            return

        # Get an OAuth access token
        resp = self.requestor(
            "POST",
            self.OAUTH_TOKEN_ENDPOINT,
            raw_data=urllib.parse.urlencode({
                "client_id": self.client_id,
                "client_secret": self.client_secret
            }).encode()
        )
        if resp.status_code < 200 or resp.status_code > 299:
            raise HttpError(
                f"Error response {resp.status_code}: {resp.body}",
                resp
            )
        self.access_token = resp.json()["access_token"]

    @staticmethod
    def _default_requestor(
        method: str,
        url: str,
        headers: Optional[Dict[str, str]]=None,
        json_data: Optional[Any]=None,
        raw_data: Optional[bytes]=None,
        timeout: int=30
    ) -> HttpResponse:
        if raw_data is not None:
            request_data = raw_data
        elif json_data is not None:
            request_data = json.dumps(json_data).encode()
        else:
            request_data = None

        try:
            response = urllib.request.urlopen(
                urllib.request.Request(
                    url,
                    method=method,
                    data=request_data,
                    headers=headers if headers is not None else {},
                ),
                timeout=timeout
            )
        except urllib.error.HTTPError as e:
            response = e

        return HttpResponse(
            status_code=response.status,
            headers=dict(response.getheaders()),
            body=response.read()
        )


def build():
    client_id = os.environ["API_CLIENT_ID"]
    client_secret = os.environ["API_CLIENT_SECRET"]
    endpoint = os.environ["API_ENDPOINT"]

    return ApiClient(
        client_id,
        client_secret,
        endpoint
    )
