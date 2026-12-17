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

    def test_discard_and_shutdown_remove_owned_tmp_dir(self):
        for action in ("discard", "shutdown"):
            with self.subTest(action=action):
                owned = Path(tempfile.mkdtemp(prefix="apple-intel-mcp-test-"))
                sibling = Path(tempfile.mkdtemp(prefix="apple-intel-mcp-other-"))
                try:
                    (owned / "face-group-1").mkdir()
                    (owned / "face-group-1" / "faces.sqlite").write_text("biometric")

                    bridge = server.SwiftBridge()
                    child = Mock()
                    child.poll.return_value = None
                    bridge._proc = child
                    bridge._tmp_dir = str(owned)

                    if action == "discard":
                        bridge._discard()
                        child.kill.assert_called_once()
                        child.wait.assert_called_once()
                    else:
                        bridge.shutdown()
                        child.terminate.assert_called_once()
                        child.wait.assert_called_once_with(timeout=5)

                    self.assertIsNone(bridge._tmp_dir)
                    self.assertFalse(owned.exists())
                    self.assertTrue(sibling.exists())
                finally:
                    server.shutil.rmtree(owned, ignore_errors=True)
                    server.shutil.rmtree(sibling, ignore_errors=True)

    async def test_spawn_passes_private_tmp_dir_in_env(self):
        bridge = server.SwiftBridge()
        fake_proc = Mock()
        fake_proc.poll.return_value = None
        fake_proc.stdout.readline.side_effect = ['{"status":"ready"}\n', '{"id":"1","success":true,"result":{}}\n']
        with patch.object(server.Path, "exists", return_value=True), \
             patch.object(server.uuid, "uuid4", return_value="1"), \
             patch.object(server.subprocess, "Popen", return_value=fake_proc) as popen:
            await bridge.call("get_model_info", {})
            passed_dir = popen.call_args.kwargs["env"]["APPLE_INTEL_TMP_DIR"]
            self.assertEqual(passed_dir, bridge._tmp_dir)
            self.assertTrue(Path(passed_dir).is_dir())
            bridge.shutdown()
        self.assertFalse(Path(passed_dir).exists())

    def test_sigterm_handler_runs_bridge_shutdown(self):
        with patch.object(server.bridge, "shutdown") as shutdown:
            with self.assertRaises(SystemExit) as ctx:
                server._handle_sigterm(server.signal.SIGTERM, None)
        self.assertEqual(ctx.exception.code, 0)
        shutdown.assert_called_once()
