"""Bridge contract unit tests; recognition payloads here are fixtures, not audio evidence."""
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import AsyncMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import server


class TranscribeTests(unittest.IsolatedAsyncioTestCase):
    async def test_default_returns_exact_legacy_string(self):
        text = "  原始逐字稿，\n"
        call = AsyncMock(return_value={"success": True, "result": {"text": text}})
        with patch.object(server.bridge, "call", call):
            result = await server.transcribe_audio("/fixture.wav")
        self.assertEqual(result, text)
        self.assertIsInstance(result, str)
        call.assert_awaited_once_with("transcribe_audio", {
            "audio_path": "/fixture.wav", "language": "zh-TW", "include_segments": False,
        })

    async def test_structured_preserves_raw_segments(self):
        payload = {"text": "fixture", "segments": [
            {"id": 0, "text": "fixture", "timestamp": 0.125, "duration": 0.375},
        ]}
        call = AsyncMock(return_value={"success": True, "result": payload})
        with patch.object(server.bridge, "call", call):
            result = await server.transcribe_audio("/fixture.wav", "en-US", True)
        self.assertEqual(result, payload)
        call.assert_awaited_once_with("transcribe_audio", {
            "audio_path": "/fixture.wav", "language": "en-US", "include_segments": True,
        })

    async def test_empty_segments_are_not_invented(self):
        payload = {"text": "", "segments": []}
        with patch.object(server.bridge, "call", AsyncMock(return_value={
            "success": True, "result": payload,
        })):
            self.assertEqual(await server.transcribe_audio("/fixture.wav", include_segments=True), payload)

    async def test_outdated_binary_cannot_silently_drop_timestamps(self):
        with patch.object(server.bridge, "call", AsyncMock(return_value={
            "success": True, "result": {"text": "old core"},
        })):
            with self.assertRaisesRegex(server.ToolError, "Rebuild"):
                await server.transcribe_audio("/fixture.wav", include_segments=True)

    async def test_error_in_both_modes(self):
        for enabled in (False, True):
            with self.subTest(include_segments=enabled):
                with patch.object(server.bridge, "call", AsyncMock(return_value={
                    "success": False, "error": "Recognition denied",
                })):
                    with self.assertRaisesRegex(server.ToolError, "Recognition denied"):
                        await server.transcribe_audio("/fixture.wav", include_segments=enabled)

    async def test_transport_error_propagates(self):
        with patch.object(server.bridge, "call", AsyncMock(side_effect=server.ToolError("IPC failed"))):
            with self.assertRaisesRegex(server.ToolError, "IPC failed"):
                await server.transcribe_audio("/fixture.wav", include_segments=True)

    async def test_bridge_serializes_flag_and_nested_response(self):
        bridge = server.SwiftBridge()
        response = {"id": "fixture", "success": True, "result": {"text": "", "segments": []}}
        with patch.object(server.uuid, "uuid4", return_value="fixture"), \
             patch.object(bridge, "_exchange", return_value=json.dumps(response)) as exchange:
            self.assertEqual(await bridge.call("transcribe_audio", {"include_segments": True}), response)
        request = json.loads(exchange.call_args.args[0])
        self.assertEqual(request["tool"], "transcribe_audio")
        self.assertIs(request["params"]["include_segments"], True)

    async def test_registered_tool_schema_exposes_opt_in(self):
        tools = await server.mcp.list_tools()
        tool = next(tool for tool in tools if tool.name == "transcribe_audio")
        option = tool.input_schema["properties"]["include_segments"]
        self.assertEqual(option["type"], "boolean")
        self.assertIs(option["default"], False)
        self.assertNotIn("include_segments", tool.input_schema.get("required", []))


if __name__ == "__main__":
    unittest.main()
