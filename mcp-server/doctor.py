"""Check the local launchd job and exercise the live HTTP server with fixed inputs."""

import asyncio
import logging
import os
import subprocess

import httpx2
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client

logging.basicConfig(level=logging.WARNING)

from server import SWIFT_BIN, _http_api_key


async def main():
    target = f"gui/{os.getuid()}/com.apple-intel-mcp.server"
    job = subprocess.run(["launchctl", "print", target], capture_output=True)
    print(f"launchd: {'loaded' if job.returncode == 0 else 'not loaded'}")
    if not os.access(SWIFT_BIN, os.X_OK):
        raise SystemExit(f"Missing executable: {SWIFT_BIN}")
    print(f"Swift: {SWIFT_BIN}")

    port = int(os.environ.get("APPLE_INTEL_PORT", "11435"))
    url = f"http://127.0.0.1:{port}/mcp"
    key = _http_api_key()
    async with httpx2.AsyncClient(trust_env=False, timeout=30) as http:
        if key:
            if (await http.get(url)).status_code != 401:
                raise SystemExit("Expected HTTP 401 without a bearer token")
            http.headers["Authorization"] = f"Bearer {key}"
        print(f"HTTP: {url} ({'bearer' if key else 'no authentication configured'})")
        async with streamable_http_client(url, http_client=http) as streams:
            async with ClientSession(*streams) as session:
                await session.initialize()
                tools = (await session.list_tools()).tools
                print(f"MCP: {len(tools)} tools")
                for name, args in [
                    ("tokenize_text", {"text": "Hello world"}),
                    ("generate_text", {"prompt": "Reply with the word Hello."}),
                ]:
                    result = await session.call_tool(name, args)
                    if result.is_error or not result.content:
                        raise SystemExit(f"{name} failed: {result.content}")
                    print(f"{name}: OK")


if __name__ == "__main__":
    try:
        asyncio.run(asyncio.wait_for(main(), timeout=45))
    except (httpx2.HTTPError, asyncio.TimeoutError) as exc:
        raise SystemExit(f"MCP check failed: {exc}") from exc
