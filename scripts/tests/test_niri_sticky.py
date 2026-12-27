import importlib.util
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "niri-sticky.py"
spec = importlib.util.spec_from_file_location("niri_sticky", SCRIPT)
sticky = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sticky)


def ws(id, output="eDP-1", active=False, focused=False):
    return {"id": id, "output": output, "is_active": active, "is_focused": focused}


def win(id, app_id="app", title="Title", workspace_id=1, is_floating=True):
    return {
        "id": id,
        "app_id": app_id,
        "title": title,
        "workspace_id": workspace_id,
        "is_floating": is_floating,
    }


class NiriStickyTests(unittest.TestCase):
    def test_auto_rules_match_expected_overlays(self):
        state = sticky.StickyState()
        self.assertTrue(state.is_auto_sticky(win(1, "zen-beta", "Picture-in-Picture")))
        self.assertTrue(state.is_auto_sticky(win(2, "zen-beta", "画中画")))
        self.assertTrue(
            state.is_auto_sticky(win(3, "top.imsyy.splayer_next", "Dynamic Island"))
        )
        self.assertTrue(
            state.is_auto_sticky(
                win(4, "SPlayer-Next", "SPlayer-Next - Desktop Lyric")
            )
        )
        self.assertTrue(state.is_auto_sticky(win(5, "nectarlink", "Nectar 岛 - PiP")))
        self.assertTrue(state.is_auto_sticky(win(6, "nectarlink", "NectarLink 收纳架")))

        self.assertFalse(state.is_auto_sticky(win(7, "top.imsyy.splayer_next", "SPlayer-Next")))
        self.assertFalse(state.is_auto_sticky(win(8, "nectarlink", "NectarLink")))
        self.assertFalse(state.is_auto_sticky(win(9, "nectarlink", "Brave · Phone")))
        self.assertFalse(state.is_auto_sticky(win(10, "nectarlink", "NectarLink Shelf Extra")))
        self.assertFalse(state.is_auto_sticky(win(11, "nectarlink", "Other Nectar Island")))

    def test_follows_workspace_switch_on_same_output_only(self):
        state = sticky.StickyState()
        state.apply_event(
            {
                "WorkspacesChanged": {
                    "workspaces": [
                        ws(1, "eDP-1", active=True, focused=True),
                        ws(2, "eDP-1", active=False),
                        ws(3, "DP-7", active=True),
                        ws(4, "DP-7", active=False),
                    ]
                }
            }
        )
        state.apply_event(
            {
                "WindowsChanged": {
                    "windows": [
                        win(10, "zen-beta", "Picture-in-Picture", workspace_id=1, is_floating=True),
                        win(11, "nectarlink", "Brave · Phone", workspace_id=3, is_floating=True),
                        win(12, "zen-beta", "Picture-in-Picture", workspace_id=1, is_floating=False),
                    ]
                }
            }
        )
        status, needs_float = state.set_pinned(state.windows[11], "toggle")
        self.assertEqual((status, needs_float), ("pinned", False))

        moves = state.apply_event({"WorkspaceActivated": {"id": 2, "focused": True}})
        self.assertEqual(moves, [(10, 2)])

        state.apply_event(
            {"WindowOpenedOrChanged": {"window": win(10, "zen-beta", "Picture-in-Picture", workspace_id=2)}}
        )
        moves = state.apply_event({"WorkspaceActivated": {"id": 3, "focused": True}})
        self.assertEqual(moves, [])

        moves = state.apply_event({"WorkspaceActivated": {"id": 4, "focused": True}})
        self.assertEqual(moves, [(11, 4)])

    def test_overview_defers_moves_until_closed(self):
        state = sticky.StickyState()
        state.apply_event(
            {
                "WorkspacesChanged": {
                    "workspaces": [ws(1, "eDP-1", active=True), ws(2, "eDP-1", active=False)]
                }
            }
        )
        state.apply_event(
            {
                "WindowsChanged": {
                    "windows": [
                        win(20, "top.imsyy.splayer_next", "Dynamic Island", workspace_id=1)
                    ]
                }
            }
        )
        self.assertEqual(state.apply_event({"OverviewOpenedOrClosed": {"is_open": True}}), [])
        self.assertEqual(state.apply_event({"WorkspaceActivated": {"id": 2, "focused": True}}), [])
        self.assertEqual(
            state.apply_event({"OverviewOpenedOrClosed": {"is_open": False}}),
            [(20, 2)],
        )

    def test_toggle_auto_floats_tiled_window_and_unpins_auto_sticky(self):
        state = sticky.StickyState()
        tiled = win(30, "kitty", "shell", workspace_id=1, is_floating=False)
        self.assertEqual(state.set_pinned(tiled, "toggle"), ("pinned", True))
        self.assertTrue(state.is_sticky(state.windows[30]))

        state.apply_event({"WindowOpenedOrChanged": {"window": tiled}})
        self.assertNotIn(30, state.pinned_ids)

        pip = win(31, "zen-beta", "Picture-in-Picture", workspace_id=1, is_floating=True)
        state.apply_event({"WindowOpenedOrChanged": {"window": pip}})
        self.assertTrue(state.is_sticky(pip))
        self.assertEqual(state.set_pinned(pip, "toggle"), ("unpinned", False))
        self.assertFalse(state.is_sticky(pip))
        self.assertEqual(state.set_pinned(pip, "toggle"), ("pinned", False))
        self.assertTrue(state.is_sticky(pip))

        state.apply_event({"WindowClosed": {"id": 31}})
        self.assertNotIn(31, state.pinned_ids)
        self.assertNotIn(31, state.unpinned_auto_ids)

    def _start_fake_niri(self, niri_sock: Path, initial_windows_fn):
        actions = []
        stream_holder = []
        stream_events = threading.Condition()

        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(str(niri_sock))
        server.listen(8)

        def fake_niri():
            while True:
                try:
                    conn, _ = server.accept()
                except OSError:
                    break
                line = conn.makefile("r", encoding="utf-8").readline()
                if not line:
                    conn.close()
                    continue
                req = json.loads(line)
                if req == "EventStream":
                    conn.sendall(b'{"Ok":"Handled"}\n')
                    conn.sendall(
                        (
                            json.dumps(
                                {
                                    "WorkspacesChanged": {
                                        "workspaces": [
                                            ws(1, "eDP-1", active=True, focused=True),
                                            ws(2, "eDP-1", active=False),
                                        ]
                                    }
                                }
                            )
                            + "\n"
                        ).encode()
                    )
                    conn.sendall(
                        (
                            json.dumps(
                                {"WindowsChanged": {"windows": initial_windows_fn()}}
                            )
                            + "\n"
                        ).encode()
                    )
                    with stream_events:
                        stream_holder.append(conn)
                        stream_events.notify_all()
                elif req == "FocusedWindow":
                    windows = initial_windows_fn()
                    focused = windows[0] if windows else None
                    conn.sendall(
                        (json.dumps({"Ok": {"FocusedWindow": focused}}) + "\n").encode()
                    )
                    conn.close()
                elif isinstance(req, dict) and "Action" in req:
                    actions.append(req["Action"])
                    conn.sendall(b'{"Ok":"Handled"}\n')
                    conn.close()

        thread = threading.Thread(target=fake_niri, daemon=True)
        thread.start()
        return server, actions, stream_holder, stream_events

    def test_daemon_socket_roundtrip_pin_and_follow(self):
        with tempfile.TemporaryDirectory() as td:
            niri_sock = Path(td) / "niri.sock"
            ctl_sock = Path(td) / "sticky.sock"

            server, actions, stream_holder, stream_events = self._start_fake_niri(
                niri_sock,
                lambda: [win(50, "kitty", "shell", workspace_id=1, is_floating=False)],
            )
            stop_event = threading.Event()
            rc_box = []

            def run():
                rc_box.append(
                    sticky.run_daemon(
                        str(niri_sock),
                        ctl_sock,
                        stop_event=stop_event,
                        reconnect_delays=(0.02, 0.02),
                    )
                )

            daemon_thread = threading.Thread(target=run, daemon=True)
            daemon_thread.start()

            with stream_events:
                self.assertTrue(
                    stream_events.wait_for(lambda: len(stream_holder) >= 1, timeout=3.0)
                )
            for _ in range(50):
                if ctl_sock.exists():
                    break
                time.sleep(0.02)

            rc = sticky.send_control_command(ctl_sock, "toggle", osd=False)
            self.assertEqual(rc, 0)

            stream_holder[0].sendall(
                (json.dumps({"WorkspaceActivated": {"id": 2, "focused": True}}) + "\n").encode()
            )
            for _ in range(50):
                if len(actions) >= 2:
                    break
                time.sleep(0.02)

            stop_event.set()
            daemon_thread.join(timeout=3.0)
            stream_holder[0].close()
            server.close()

            self.assertEqual(rc_box, [0])
            self.assertEqual(actions[0], {"MoveWindowToFloating": {"id": 50}})
            self.assertEqual(
                actions[1],
                {
                    "MoveWindowToWorkspace": {
                        "window_id": 50,
                        "reference": {"Id": 2},
                        "focus": False,
                    }
                },
            )

    def test_daemon_reconnects_after_event_stream_drop_and_preserves_pins(self):
        with tempfile.TemporaryDirectory() as td:
            niri_sock = Path(td) / "niri.sock"
            ctl_sock = Path(td) / "sticky.sock"

            is_floating = [False]
            server, actions, stream_holder, stream_events = self._start_fake_niri(
                niri_sock,
                lambda: [
                    win(50, "kitty", "shell", workspace_id=1, is_floating=is_floating[0])
                ],
            )
            stop_event = threading.Event()
            rc_box = []

            def run():
                rc_box.append(
                    sticky.run_daemon(
                        str(niri_sock),
                        ctl_sock,
                        stop_event=stop_event,
                        reconnect_delays=(0.02, 0.02, 0.02),
                    )
                )

            daemon_thread = threading.Thread(target=run, daemon=True)
            daemon_thread.start()

            with stream_events:
                self.assertTrue(
                    stream_events.wait_for(lambda: len(stream_holder) >= 1, timeout=3.0)
                )
            for _ in range(50):
                if ctl_sock.exists():
                    break
                time.sleep(0.02)

            self.assertEqual(sticky.send_control_command(ctl_sock, "toggle", osd=False), 0)
            is_floating[0] = True

            stream_holder[0].close()

            with stream_events:
                self.assertTrue(
                    stream_events.wait_for(lambda: len(stream_holder) >= 2, timeout=3.0)
                )
            self.assertTrue(ctl_sock.exists())

            stream_holder[1].sendall(
                (json.dumps({"WorkspaceActivated": {"id": 2, "focused": True}}) + "\n").encode()
            )
            for _ in range(50):
                if len(actions) >= 2:
                    break
                time.sleep(0.02)

            stop_event.set()
            daemon_thread.join(timeout=3.0)
            stream_holder[1].close()
            server.close()

            self.assertEqual(rc_box, [0])
            self.assertEqual(
                actions[1],
                {
                    "MoveWindowToWorkspace": {
                        "window_id": 50,
                        "reference": {"Id": 2},
                        "focus": False,
                    }
                },
            )

    def test_daemon_exits_nonzero_when_ipc_disappears(self):
        with tempfile.TemporaryDirectory() as td:
            niri_sock = Path(td) / "niri.sock"
            ctl_sock = Path(td) / "sticky.sock"

            server, _actions, stream_holder, stream_events = self._start_fake_niri(
                niri_sock,
                lambda: [win(50, "kitty", "shell", workspace_id=1, is_floating=True)],
            )
            rc_box = []

            def run():
                rc_box.append(
                    sticky.run_daemon(
                        str(niri_sock),
                        ctl_sock,
                        reconnect_delays=(0.02, 0.02),
                    )
                )

            daemon_thread = threading.Thread(target=run, daemon=True)
            daemon_thread.start()

            with stream_events:
                self.assertTrue(
                    stream_events.wait_for(lambda: len(stream_holder) >= 1, timeout=3.0)
                )
            for _ in range(50):
                if ctl_sock.exists():
                    break
                time.sleep(0.02)

            server.close()
            niri_sock.unlink(missing_ok=True)
            stream_holder[0].close()

            daemon_thread.join(timeout=3.0)
            self.assertFalse(daemon_thread.is_alive())
            self.assertEqual(rc_box, [1])
            self.assertFalse(ctl_sock.exists())

    def test_show_osd_ignores_timeout(self):
        with (
            mock.patch.object(sticky.shutil, "which", return_value="/usr/bin/noctalia"),
            mock.patch.object(
                sticky.subprocess,
                "run",
                side_effect=subprocess.TimeoutExpired(["noctalia"], 1.5),
            ),
        ):
            sticky.show_osd("pinned", "Example")

    def test_handle_control_command_rolls_back_when_float_fails(self):
        state = sticky.StickyState()
        tiled = win(60, "kitty", "shell", workspace_id=1, is_floating=False)
        state.windows[60] = dict(tiled)
        with (
            mock.patch.object(sticky, "focused_window", return_value=tiled),
            mock.patch.object(
                sticky, "move_window_to_floating", side_effect=OSError("ipc broken")
            ),
            self.assertRaises(OSError),
        ):
            sticky.handle_control_command(state, "/fake.sock", "toggle")
        self.assertNotIn(60, state.pinned_ids)
        self.assertFalse(state.windows[60]["is_floating"])

    def test_daemon_refuses_to_unlink_active_control_socket(self):
        with tempfile.TemporaryDirectory() as td:
            niri_sock = Path(td) / "niri.sock"
            ctl_sock = Path(td) / "sticky.sock"

            server, _actions, stream_holder, stream_events = self._start_fake_niri(
                niri_sock,
                lambda: [win(50, "kitty", "shell", workspace_id=1, is_floating=True)],
            )
            stop_event = threading.Event()
            rc_box = []
            daemon_thread = threading.Thread(
                target=lambda: rc_box.append(
                    sticky.run_daemon(
                        str(niri_sock),
                        ctl_sock,
                        stop_event=stop_event,
                        reconnect_delays=(0.02,),
                    )
                ),
                daemon=True,
            )
            daemon_thread.start()
            with stream_events:
                self.assertTrue(
                    stream_events.wait_for(lambda: len(stream_holder) >= 1, timeout=3.0)
                )
            for _ in range(50):
                if ctl_sock.exists():
                    break
                time.sleep(0.02)

            second_rc = sticky.run_daemon(
                str(niri_sock),
                ctl_sock,
                stop_event=threading.Event(),
                reconnect_delays=(0.02,),
            )
            self.assertEqual(second_rc, 1)
            self.assertTrue(ctl_sock.exists())
            self.assertEqual(sticky.send_control_command(ctl_sock, "list", osd=False), 0)

            stop_event.set()
            daemon_thread.join(timeout=3.0)
            stream_holder[0].close()
            server.close()
            self.assertEqual(rc_box, [0])

    def test_daemon_sigterm_wakes_self_pipe_immediately(self):
        with tempfile.TemporaryDirectory() as td:
            niri_sock = Path(td) / "niri.sock"
            server, _actions, stream_holder, stream_events = self._start_fake_niri(
                niri_sock,
                lambda: [win(50, "kitty", "shell", workspace_id=1, is_floating=True)],
            )
            env = os.environ | {
                "NIRI_SOCKET": str(niri_sock),
                "XDG_RUNTIME_DIR": td,
            }
            proc = subprocess.Popen(
                [sys.executable, "-B", str(SCRIPT), "daemon"],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                with stream_events:
                    self.assertTrue(
                        stream_events.wait_for(lambda: len(stream_holder) >= 1, timeout=3.0)
                    )
                for _ in range(50):
                    if (Path(td) / "niri-sticky.sock").exists():
                        break
                    time.sleep(0.02)
                t0 = time.monotonic()
                proc.send_signal(signal.SIGTERM)
                rc = proc.wait(timeout=3.0)
                elapsed = time.monotonic() - t0
                self.assertEqual(rc, 0)
                self.assertLess(elapsed, 0.5)
                self.assertFalse((Path(td) / "niri-sticky.sock").exists())
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=3.0)
                for conn in stream_holder:
                    conn.close()
                server.close()


if __name__ == "__main__":
    unittest.main()
