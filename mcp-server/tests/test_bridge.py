import asyncio
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import server


class BridgeTests(unittest.IsolatedAsyncioTestCase):
    def test_http_key_sources(self):
        with tempfile.TemporaryDirectory() as directory, \
             patch.object(server, "KEY_FILE", Path(directory) / "http.key"), \
             patch.dict(server.os.environ, APPLE_INTEL_API_KEY=""):
            self.assertEqual(server._http_api_key(), "")
            server.KEY_FILE.write_text("\n")
            with self.assertRaisesRegex(RuntimeError, "Empty HTTP key"):
                server._http_api_key()
            server.KEY_FILE.write_text("test-file-key\n")
            self.assertEqual(server._http_api_key(), "test-file-key")
            server.os.environ["APPLE_INTEL_API_KEY"] = "  test-env-key \n"
            self.assertEqual(server._http_api_key(), "test-env-key")

    async def test_missing_binary_reports_build_hint(self):
        bridge = server.SwiftBridge()
        with patch.object(server, "SWIFT_BIN", Path("/nonexistent/AppleIntelCore")):
            with self.assertRaisesRegex(server.ToolError, "swift build -c release"):
                await bridge.call("tokenize_text", {})

    async def test_empty_ready_line_reports_startup_failure(self):
        bridge = server.SwiftBridge()
        fake_proc = Mock()
        fake_proc.poll.return_value = None
        fake_proc.stdout.readline.return_value = ""
        with patch.object(server.Path, "exists", return_value=True), \
             patch.object(server.subprocess, "Popen", return_value=fake_proc):
            with self.assertRaisesRegex(server.ToolError, "before reporting ready"):
                await bridge.call("tokenize_text", {})
        fake_proc.kill.assert_called_once()
        fake_proc.wait.assert_called_once()

    async def test_wrong_id_discards_response(self):
        bridge = server.SwiftBridge()
        with patch.object(bridge, "_exchange", return_value='{"id":"old","success":true}'):
            with self.assertRaisesRegex(server.ToolError, "ID mismatch"):
                await bridge.call("tokenize_text", {})

    async def test_cancel_and_timeout_reap_child_before_reuse(self):
        for cancel in (True, False):
            with self.subTest(cancel=cancel):
                bridge = server.SwiftBridge()
                child = Mock()
                child.poll.return_value = None
                bridge._proc = child
                started = asyncio.Event()

                async def stall(line):
                    started.set()
                    await asyncio.Event().wait()

                with patch.object(bridge, "_exchange", AsyncMock(side_effect=stall)), \
                     patch.object(server, "CALL_TIMEOUT_SECONDS", 10 if cancel else 0.05):
                    task = asyncio.create_task(bridge.call("transcribe_audio", {}))
                    await asyncio.wait_for(started.wait(), 1)
                    if cancel:
                        task.cancel()
                    with self.assertRaises(asyncio.CancelledError if cancel else server.ToolError):
                        await task
                child.kill.assert_called_once()
                child.wait.assert_called_once()
                self.assertIsNone(bridge._proc)
                with patch.object(bridge, "_exchange", side_effect=lambda line: line):
                    self.assertEqual((await bridge.call("next", {}))["tool"], "next")

    async def test_http_guard(self):
        app, send = AsyncMock(), AsyncMock()
        guard = server._bearer_guard(app, "test-only")
        await guard({"type": "http"}, None, send)
        self.assertEqual(send.await_args_list[0].args[0]["status"], 401)
        app.assert_not_awaited()
        await guard({"type": "http", "headers": [(b"authorization", b"Bearer test-only")]}, None, send)
        app.assert_awaited_once()
