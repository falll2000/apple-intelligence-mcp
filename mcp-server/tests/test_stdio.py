import asyncio
from pathlib import Path
import sys
import unittest

from mcp import ClientSession
from mcp.client.stdio import StdioServerParameters, stdio_client

ROOT = Path(__file__).resolve().parents[2]


class StdioTests(unittest.IsolatedAsyncioTestCase):
    async def test_handshake_and_tools(self):
        await asyncio.wait_for(self.check_server(), timeout=30)

    async def check_server(self):
        params = StdioServerParameters(
            command=sys.executable, args=[str(ROOT / "mcp-server/server.py"), "--stdio"],
        )
        async with stdio_client(params) as transport:
            async with ClientSession(*transport) as session:
                await session.initialize()
                tools = {t.name: t for t in (await session.list_tools()).tools}
                self.assertIn("ocr", tools["vision_analyze"].input_schema["properties"]["mode"]["enum"])
                self.assertIn("include_segments", tools["transcribe_audio"].input_schema["properties"])
                self.assertIn("get_model_info", tools)
                self.assertIn("analyze_music", tools)
                self.assertIn("group_faces", tools)
                self.assertFalse(tools["synthesize_speech"].annotations.read_only_hint)
                self.assertFalse(tools["synthesize_speech"].annotations.destructive_hint)
                if sys.platform == "darwin":
                    result = await session.call_tool("tokenize_text", {"text": "Hello world"})
                    self.assertFalse(result.is_error)
                    self.assertIn("Hello", result.content[0].text)
