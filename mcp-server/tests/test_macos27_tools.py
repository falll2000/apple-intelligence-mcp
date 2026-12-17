"""Contract tests for macOS 27 capabilities and backwards-compatible defaults."""
from pathlib import Path
import sys
import unittest
from unittest.mock import AsyncMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import server


class MacOS27ToolsTests(unittest.IsolatedAsyncioTestCase):
    async def test_get_model_info(self):
        payload = {
            "available": True,
            "availability": "available",
            "compiled_with_macos_27_sdk": True,
            "macos_27_runtime": True,
            "variant": "AFM 3 Core Advanced",
            "context_size": 8192,
            "capabilities": {
                "vision": True,
                "guided_generation": True,
                "reasoning": False,
                "tool_calling": True,
            },
        }
        call = AsyncMock(return_value={"success": True, "result": payload})
        with patch.object(server.bridge, "call", call):
            self.assertEqual(await server.get_model_info(), payload)
        call.assert_awaited_once_with("get_model_info", {})

    async def test_generate_text_defaults_and_multimodal_params(self):
        call = AsyncMock(return_value={"success": True, "result": {"text": "OK"}})
        with patch.object(server.bridge, "call", call):
            self.assertEqual(await server.generate_text("hello"), "OK")
        call.assert_awaited_once_with("generate_text", {"prompt": "hello"})

        call.reset_mock()
        with patch.object(server.bridge, "call", call):
            result = await server.generate_text(
                "describe",
                system_prompt="be brief",
                image_paths=["/tmp/a.png"],
                enable_vision_tools=True,
            )
        self.assertEqual(result, "OK")
        call.assert_awaited_once_with("generate_text", {
            "prompt": "describe",
            "system_prompt": "be brief",
            "image_paths": ["/tmp/a.png"],
            "enable_vision_tools": True,
        })

    async def test_generate_text_structured_multimodal_parses_json(self):
        call = AsyncMock(return_value={
            "success": True,
            "result": {"json": '{"items": ["a", "b"]}', "schema": "list"},
        })
        with patch.object(server.bridge, "call", call):
            result = await server.generate_text_structured(
                "list items",
                schema="list",
                image_paths=["/tmp/a.png"],
            )
        self.assertEqual(result, {"json": {"items": ["a", "b"]}, "schema": "list"})
        call.assert_awaited_once_with("generate_text_structured", {
            "prompt": "list items",
            "schema": "list",
            "image_paths": ["/tmp/a.png"],
        })

    async def test_analyze_music_and_group_faces(self):
        music_payload = {"bpm": 120.0, "key": "c major"}
        call = AsyncMock(return_value={"success": True, "result": music_payload})
        with patch.object(server.bridge, "call", call):
            self.assertEqual(await server.analyze_music("/tmp/song.wav"), music_payload)
        call.assert_awaited_once_with("analyze_music", {"audio_path": "/tmp/song.wav"})

        faces_payload = {"image_count": 2, "entity_count": 1, "face_count": 2, "groups": [], "ungrouped_images": []}
        call = AsyncMock(return_value={"success": True, "result": faces_payload})
        with patch.object(server.bridge, "call", call):
            self.assertEqual(await server.group_faces(["/tmp/1.jpg", "/tmp/2.jpg"]), faces_payload)
        call.assert_awaited_once_with("group_faces", {"image_paths": ["/tmp/1.jpg", "/tmp/2.jpg"]})

    async def test_macos_26_unavailable_error_propagates(self):
        with patch.object(server.bridge, "call", AsyncMock(return_value={
            "success": False,
            "error": "analyze_music requires macOS 27 or later (built with Xcode 27+).",
        })):
            with self.assertRaisesRegex(server.ToolError, "macOS 27"):
                await server.analyze_music("/tmp/song.wav")

    async def test_registered_schemas(self):
        tools = {t.name: t for t in await server.mcp.list_tools()}
        for name in ("get_model_info", "analyze_music", "group_faces"):
            self.assertIn(name, tools)
            self.assertTrue(tools[name].annotations.read_only_hint)
        for name in ("generate_text", "generate_text_structured"):
            props = tools[name].input_schema["properties"]
            self.assertIn("image_paths", props)
            self.assertIn("enable_vision_tools", props)


if __name__ == "__main__":
    unittest.main()
