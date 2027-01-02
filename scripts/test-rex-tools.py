#!/usr/bin/env python3
"""Rex helper の unit test。REX_TEST_INTEGRATION=1 で専用 session を検証する。"""
import copy
import importlib.machinery
import importlib.util
import os
import shutil
import signal
import subprocess
import tempfile
import time
from concurrent.futures import Future
from pathlib import Path
import unittest
from unittest.mock import Mock, patch
import uuid

loader = importlib.machinery.SourceFileLoader("rex_tools", str(Path(__file__).with_name("rex-tools")))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)


def split(a="a", b="b", ratio=.6):
    return {"split": {"direction": "horizontal", "ratio": ratio,
                      "before": {"block_id": a}, "after": {"block_id": b}}}


class UnitTests(unittest.TestCase):
    def snapshot(self):
        return {"version": 1, "updated": time.time(), "cwd": "/tmp/project", "host": "local", "session": "project",
                "stats": {"CPU": "25%", "RAM": "82%", "GPU": "", "Disk": "11%", "Git": "main +42/-18"},
                "usage": [{"provider": "claude", "window": "weekly", "percent": "0%", "reset": ""},
                          {"provider": "codex", "window": "", "percent": "未取得", "reset": ""}],
                "agents": [{"session": "test", "app": "pi", "state": "working", "message": "テスト中", "updated": "yesterday"}]}

    def test_metadata_cache_roundtrip_and_permissions(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "cache/data.json"
            data = self.snapshot()
            tool.save_metadata_cache(path, data)
            self.assertEqual(tool.read_metadata_cache(path), data)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            path.write_text('{"version":1}')
            self.assertIsNone(tool.read_metadata_cache(path))
            path.write_text('not json')
            self.assertIsNone(tool.read_metadata_cache(path))

    def test_session_agents_skips_popups_and_keeps_block_order(self):
        session = {"session_id": "s", "label": "work"}
        entries = [{"block_id": "a"}, {"block_id": "p", "label": tool.TAG + "metadata/a"}, {"block_id": "b"}]

        def status(_session, block, _method):
            time.sleep(.05 if block == "a" else 0)
            return {"records": [{"app": block, "state": "working", "updated_at": "now"}]}
        with patch.object(tool, "blocks", return_value=entries), patch.object(tool, "terminal", side_effect=status):
            self.assertEqual([row["app"] for row in tool.session_agents(session)], ["a", "b"])
        with patch.object(tool, "blocks", side_effect=RuntimeError("gone")):
            self.assertEqual(tool.session_agents(session)[0]["state"], "取得失敗")

    def test_with_tools_finds_mise_shims(self):
        with tempfile.TemporaryDirectory() as home:
            shims = Path(home) / ".local/share/mise/shims"
            shims.mkdir(parents=True)
            (shims / "fake-tool").write_text("#!/bin/sh\necho shim $1\n")
            (shims / "fake-tool").chmod(0o755)
            result = subprocess.run(tool.with_tools(["fake-tool", "ok"]), capture_output=True, text=True,
                                    env={"HOME": home, "PATH": "/usr/bin:/bin"})
            self.assertEqual(result.stdout, "shim ok\n")

    def test_usage_keeps_zero_separate_from_missing(self):
        with patch.object(tool, "command_text", return_value="icon\x1fweekly\x1fgauge\x1f0%\x1f2d"):
            self.assertEqual(tool.usage_rows("claude")[0]["percent"], "0%")
        with patch.object(tool, "command_text", return_value="icon\x1f--"):
            row = tool.usage_rows("claude")[0]
            self.assertEqual((row["icon"], row["percent"]), ("icon", "未取得"))
        with patch.object(tool, "command_text", return_value="取得失敗"):
            row = tool.usage_rows("agy")[0]
            self.assertEqual((row["icon"], row["percent"]), ("", "未取得"))

    def test_rex_binary_falls_back_to_local_bin(self):
        with tempfile.TemporaryDirectory() as home:
            local_rex = Path(home) / ".local/bin/rex"
            local_rex.parent.mkdir(parents=True)
            local_rex.write_text("#!/bin/sh\n")
            local_rex.chmod(0o755)
            with patch.object(tool.shutil, "which", return_value=None), \
                 patch.object(tool.Path, "home", return_value=Path(home)):
                self.assertEqual(tool.rex_binary(), str(local_rex))

    def test_panel_narrow_layout_details_and_bar(self):
        data = self.snapshot()
        wide = tool.metadata_rows(data, 90)
        narrow = tool.metadata_rows(data, 40)
        self.assertGreater(len(narrow), len(wide))
        # 色を分ける行は [(text, role), ...]。
        segments = [seg for row in wide for seg in (row if isinstance(row, list) else [row])]
        text = "\n".join(t for t, _ in segments)
        self.assertIn('[----------] 0%', text)
        self.assertIn('未取得', text)
        self.assertNotIn('yesterday', text)
        self.assertIn('yesterday', str(tool.metadata_rows(data, 90, True)))
        self.assertEqual(tool.cell('日本abc', 5), '日本a')

    def test_usage_rows_use_provider_color_and_icon(self):
        data = self.snapshot()
        data["usage"] = [{"provider": "claude", "icon": "\U000f06c4", "window": "weekly", "percent": "85%", "reset": "1h"},
                         {"provider": "agy", "icon": "\U000f0067", "window": "gemini weekly", "percent": "10%", "reset": "6d23h"},
                         {"provider": "codex", "window": "weekly", "percent": "10%", "reset": "1h"}]
        rows = [row for row in tool.metadata_rows(data, 90) if isinstance(row, list)]
        (claude_label, claude_role), (_, claude_usage) = rows[0]
        self.assertTrue(claude_label.startswith("\U000f06c4 Claude · weekly"))
        self.assertEqual((claude_role, claude_usage), ("provider-claude", "warning"))
        (agy_label, agy_role), (_, agy_usage) = rows[1]
        self.assertTrue(agy_label.startswith("\U000f0067 Agy · gemini weekly"))
        self.assertEqual((agy_role, agy_usage), ("provider-agy", ""))
        self.assertIn("agy", tool.PROVIDER_COLORS)
        self.assertEqual(rows[2][1][1], "")  # 80% 未満は既定色
        self.assertEqual(tool.plain("\U000f06c4\x07"), "\U000f06c4")  # Nerd Font は残し制御文字は除く

    def test_fresh_cache_draws_without_collecting(self):
        screen = Mock()
        screen.getch.return_value = ord('q')
        with patch.object(tool.curses, "curs_set"), patch.object(tool.curses, "has_colors", return_value=False), \
             patch.object(tool, "read_metadata_cache", return_value=self.snapshot()), \
             patch.object(tool, "draw_metadata", return_value=0) as draw, \
             patch.object(tool, "refresh_metadata") as collect, patch.object(tool, "api"):
            tool.screen(screen, "metadata", "s", "b")
        self.assertIsNotNone(draw.call_args_list[0].args[1])
        collect.assert_not_called()

    def test_failed_refresh_preserves_previous_snapshot(self):
        data = self.snapshot()
        data['updated'] -= 60
        future = Future()
        future.set_exception(RuntimeError('offline'))
        screen = Mock()
        screen.getch.side_effect = [-1, ord('q')]
        with patch.object(tool.curses, "curs_set"), patch.object(tool.curses, "has_colors", return_value=False), \
             patch.object(tool, "read_metadata_cache", return_value=data), \
             patch.object(tool, "draw_metadata", return_value=0) as draw, \
             patch.object(tool, "ThreadPoolExecutor") as pool, patch.object(tool, "api"):
            pool.return_value.__enter__.return_value.submit.return_value = future
            tool.screen(screen, "metadata", "s", "b")
        self.assertEqual(draw.call_args.args[1], data)
        self.assertEqual(draw.call_args.args[3], 'offline')

    def test_pi_peers_skip_self_and_never_forward_dialog_text(self):
        session = {"session_id": "s", "label": "work"}
        records = [{"app": "pi", "state": "blocked", "msg": "private dialog", "updated_at": "now"},
                   {"app": "pi", "id": "pi-bg", "state": "working", "updated_at": "now"}]
        with patch.object(tool.sys, "argv", ["rex-tools", "agents", "--block", "self"]), \
             patch.dict(os.environ, {"REX_SERVER": "", "REX_SESSION": ""}), \
             patch.object(tool, "rex", return_value={"sessions": [session]}), \
             patch.object(tool, "blocks", return_value=[{"block_id": "self"}, {"block_id": "other"}]), \
             patch.object(tool, "terminal", return_value={"records": records}) as terminal, \
             patch("builtins.print") as output:
            tool.main()
        terminal.assert_called_once_with("s", "other", "program_status")
        self.assertEqual([call.args[0] for call in output.call_args_list],
                         ["work · pi · blocked", "work · pi BG · working"])

    def test_metadata_cli_renders_segmented_rows(self):
        with patch.object(tool.sys, "argv", ["rex-tools", "metadata", "--session", "s", "--block", "b"]), \
             patch.dict(os.environ, {"REX_SERVER": ""}), \
             patch.object(tool, "metadata", return_value=self.snapshot()), \
             patch("builtins.print") as mock_print:
            tool.main()
        output = "\n".join(call.args[0] for call in mock_print.call_args_list)
        self.assertIn("Claude · weekly", output)
        self.assertIn("[----------] 0%", output)

    def test_dev_action_dispatches_without_prefix_menu(self):
        with patch.object(tool.sys, "argv", ["rex-tools", "view", "dev", "--session", "s", "--block", "b"]), \
             patch.dict(os.environ, {"REX_SERVER": ""}), \
             patch.object(tool, "origin", return_value="anchor"), patch.object(tool, "template") as template:
            tool.main()
        template.assert_called_once_with("s", "anchor")

    def test_prefix_ignores_resize_until_user_key(self):
        for key in (27, ord("g")):
            with self.subTest(key=key):
                screen = Mock()
                screen.getch.side_effect = [-1, tool.curses.KEY_RESIZE, tool.curses.KEY_RESIZE, key]
                with patch.object(tool.curses, "curs_set"), patch.object(tool, "draw") as draw:
                    self.assertEqual(tool.screen(screen, "prefix", "s", "b"), key)
                self.assertEqual(draw.call_count, 4)

    def test_plain_removes_terminal_and_tmux_controls(self):
        self.assertEqual(tool.plain("\x1b[31mred\x1b[0m#[fg=red]\x1f20%\x07"), "red  20%")

    def test_layout_shape_ignores_ids_and_ratio(self):
        self.assertEqual(tool.shape(split()), tool.shape(split("c", "d", .4)))

    def test_restore_changes_only_ratio(self):
        with patch.object(tool, "api") as api:
            tool.restore_layout("s", split("c", "d", .4), split())
        api.assert_called_once_with("s", "session.resize_pane", direction="horizontal",
                                    before_block_id="c", after_block_id="d", ratio=.6)

    def test_restore_rejects_topology_before_any_mutation(self):
        with patch.object(tool, "api") as api:
            with self.assertRaises(RuntimeError):
                tool.restore_layout("s", {"block_id": "a"}, split())
        api.assert_not_called()

    def test_swap_picks_two_panes_of_layout(self):
        layout = split()
        layout["split"]["before"]["rect"] = [0, 0, .6, 1]
        layout["split"]["after"]["rect"] = [.6, 0, .4, 1]
        popup = {"rect": [.1, .1, .8, .8], "block_id": "p"}
        hidden = {"rect": [.7, .1, .2, .2], "block_id": "h"}
        floating = {"rect": [.65, 0, .35, .5], "block_id": "f"}
        layers = [{"layout": layout, "blocks": [{"block_id": "a"}]}, {"layout": hidden, "blocks": [{"block_id": "h"}]},
                  {"layout": floating, "blocks": [{"block_id": "f"}]},
                  {"layout": popup, "blocks": [{"block_id": "p", "label": tool.TAG + "swap/a"}]}]
        with patch.object(tool, "window_layers", return_value=layers), \
             patch.object(tool, "blocks", return_value=[{"block_id": "a", "label": "shell"},
                                                        {"block_id": "p", "label": tool.TAG + "swap/a"}]), \
             patch.object(tool, "terminal", return_value={"foreground": {"name": "zsh"}}), \
             patch.object(tool, "choose", side_effect=lambda rows, header: rows[-1]) as choose, \
             patch.object(tool, "rex_binary", return_value="rex"), \
             patch.object(tool, "run", return_value=Mock(returncode=0)) as run:
            tool.swap("s", "a")
        # floating pane は候補に含め、dotfiles の popup と上の layer に隠れた pane は除く。
        self.assertEqual(choose.call_args_list[0].args[0], ["1* 60x100% @0,0  shell  zsh", "2  40x100% @60,0    zsh",
                                                            "3  35x50% @65,0    zsh"])
        # 2回目は1回目の選択を除く。
        self.assertEqual(choose.call_args_list[1].args[0], ["1* 60x100% @0,0  shell  zsh", "2  40x100% @60,0    zsh"])
        self.assertEqual(run.call_args.args[0][-5:], ["swap", "-s", "s", "f", "b"])

    def test_tiled_layout_from_floating_pane_uses_its_window(self):
        view = {"windows": [
            {"layers": [{"kind": "tiled", "blocks": [{"block_id": "x"}], "layout": "other"}]},
            {"layers": [{"kind": "tiled", "blocks": [{"block_id": "a"}], "layout": "mine"},
                        {"kind": "floating", "blocks": [{"block_id": "f"}]}]}]}
        with patch.object(tool, "api", return_value=view):
            self.assertEqual(tool.tiled_layout("s", "f"), "mine")
            with self.assertRaises(RuntimeError):
                tool.tiled_layout("s", "missing")

    def test_cwd_decodes_osc7(self):
        with patch.object(tool, "terminal", return_value={"pwd": "file://localhost/tmp/a%20b"}), \
             patch.object(Path, "is_dir", return_value=True):
            self.assertEqual(tool.cwd_for("s", "b"), "/tmp/a b")

    def test_cwd_missing_is_not_home_fallback(self):
        with patch.object(tool, "terminal", return_value={}):
            with self.assertRaises(RuntimeError):
                tool.cwd_for("s", "b")

    def test_popup_from_popup_resolves_original(self):
        with patch.object(tool, "blocks", return_value=[{"block_id": "p", "label": tool.TAG + "prefix/block:source"}]):
            self.assertEqual(tool.origin("s", "p"), "block:source")

    @unittest.skipUnless(shutil.which("luajit"), "luajit がない")
    def test_popup_lua(self):
        # popup の作成は init.lua の popup.lua。rex を mock した Lua の test を実行する。
        result = subprocess.run(["luajit", str(Path(__file__).with_name("test-rex-popup.lua"))],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_prefix_menu_opens_popup_through_action(self):
        with patch.object(tool, "curses") as curses, patch.object(tool, "api"), patch.object(tool, "rex") as rex, \
             patch("sys.argv", ["rex-tools", "view", "prefix", "--session", "s", "--block", "a", "--client", "c"]):
            curses.wrapper.return_value = ord("g")
            tool.main()
        rex.assert_called_once_with("-C", "c", "do", "dotfiles_git", "-s", "s", "-b", "a")


@unittest.skipUnless(os.environ.get("REX_TEST_INTEGRATION") == "1", "opt-in Rex integration")
class IntegrationTests(unittest.TestCase):
    def test_loaded_native_prefix_keymap(self):
        bindings = {tuple(b["keys"]): b for b in tool.rex("keymap", "--json")["bindings"]}
        self.assertNotIn(("ctrl+space",), bindings)
        for key, kind in tool.POPUPS.items():
            key = "shift+" + key.lower() if key.isupper() else key
            self.assertEqual(bindings[("ctrl+space", key)]["action"], "dotfiles_" + kind)
        self.assertEqual(bindings[("ctrl+space", "c")]["action"], "client.tab.new")
        self.assertEqual(bindings[("ctrl+space", "shift+/")]["action"], "dotfiles_prefix")
        self.assertEqual(bindings[("ctrl+space", "ctrl+space")]["args"], {"key": "ctrl+space"})
        self.assertEqual(bindings[("ctrl+space", "shift+n")]["action"], "dotfiles_dev")

    def test_config_loads_manifest_plugins(self):
        source = Path(__file__).resolve().parent.parent / "common/rex/.config/rex/init.lua"
        with tempfile.TemporaryDirectory() as tmp:
            config, plugins = Path(tmp, "config"), Path(tmp, "rex/plugins")
            config.mkdir()
            (plugins / "root/").mkdir(parents=True)
            (plugins / "nested/lua/nested").mkdir(parents=True)
            body = 'return {{ setup = function() rex.bind("{}", "client.tab.new") end }}'
            (plugins / "root/init.lua").write_text(body.format("ctrl+alt+1"))
            (plugins / "nested/lua/nested/init.lua").write_text(body.format("ctrl+alt+2"))
            (config / "plugins.txt").write_text("# comment\nroot o/root abc\nnested o/nested abc lua\n")
            # init.lua が require する同じ directory の module も置く。
            for module in source.parent.glob("*.lua"):
                if module.name != "init.lua":
                    (config / module.name).write_text(module.read_text())

            def bindings(extra):
                (config / "init.lua").write_text(source.read_text() + extra)
                result = tool.run([tool.rex_binary(), "config", "check", str(config / "init.lua")],
                                  env={**os.environ, "XDG_DATA_HOME": tmp})
                self.assertEqual(result.returncode, 0, result.stderr)
                return int(next(line.split()[1] for line in result.stdout.splitlines()
                                if line.startswith("bindings:")))

            base = bindings("")
            # 未取得の plugin は警告だけで、設定全体は読み込まれる。
            loaded = bindings('plugin("root")\nplugin("nested")\nplugin("missing")\n')
            self.assertEqual(loaded, base + 2)

    def test_lifecycle_and_layout(self):
        created = tool.rex("new", "dotfiles-rex-test-" + uuid.uuid4().hex[:8], "--cwd", "/tmp", "--json")
        session = created["session_id"]
        anchor = created["initial_windows"][0]["block_ids"][0]
        try:
            # cwd は prompt よりも process API で取得できる。
            popup_action = lambda kind, block: tool.rex("do", "dotfiles_" + kind, "-s", session, "-b", block)
            # popup は pane の cwd を使うため、shell が起動して cwd を報告するまで待つ。
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and not (tool.terminal(session, anchor, "process").get("foreground") or {}).get("cwd"):
                time.sleep(.05)
            popup_action("scratch", anchor)
            popup = next(b for b in tool.blocks(session) if b["label"].startswith(tool.TAG))
            pid = tool.terminal(session, popup["block_id"], "process")["child"]["pid"]
            popup_action("scratch", popup["block_id"])
            self.assertEqual(next(b for b in tool.blocks(session) if b["block_id"] == popup["block_id"])["placement"], "detached")
            popup_action("scratch", anchor)
            self.assertEqual(tool.terminal(session, popup["block_id"], "process")["child"]["pid"], pid)
            self.assertEqual(len([b for b in tool.blocks(session) if b["label"].startswith(tool.TAG)]), 1)
            tool.api(session, "session.new_split", anchor_id=anchor, direction="horizontal", side="after", ratio=.65,
                     layout={"block": {"flavor": tool.TERMINAL + ".shell"}})
            original = tool.tiled_layout(session, anchor)
            changed = copy.deepcopy(original)
            changed["split"]["ratio"] = .4
            tool.restore_layout(session, original, changed)
            self.assertAlmostEqual(tool.tiled_layout(session, anchor)["split"]["ratio"], .4)
            tool.restore_layout(session, tool.tiled_layout(session, anchor), original)
            self.assertAlmostEqual(tool.tiled_layout(session, anchor)["split"]["ratio"], .65)
            before = [bid for bid, _ in tool.panes(tool.tiled_layout(session, anchor))]
            with patch.object(tool, "choose", side_effect=lambda rows, header: rows[0]):
                tool.swap(session, anchor)
            self.assertEqual([bid for bid, _ in tool.panes(tool.tiled_layout(session, anchor))], before[::-1])
            popup_action("prefix", anchor)
            menu = next(b for b in tool.blocks(session) if b["label"].startswith(tool.TAG + "prefix/"))
            deadline = time.monotonic() + 5
            captured = ""
            while time.monotonic() < deadline:
                captured = tool.run([tool.rex_binary(), "capture", "-s", session, "-b", menu["block_id"], "--trim"]).stdout
                if "PREFIX" in captured:
                    break
                time.sleep(.05)
            self.assertIn("PREFIX", captured)
            # GUI が popup の寸法を通知したときと同じ resize signal。
            menu_pid = tool.terminal(session, menu["block_id"], "process")["child"]["pid"]
            os.kill(menu_pid, signal.SIGWINCH)
            waiting = tool.run([tool.rex_binary(), "wait", menu["block_id"], "-s", session, "--for", "300ms"])
            self.assertIn("wait timed out", waiting.stderr)
            self.assertTrue(any(b["block_id"] == menu["block_id"] for b in tool.blocks(session)))
            tool.rex("send-key", "-s", session, "-b", menu["block_id"], "escape")
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                if not any(b["block_id"] == menu["block_id"] for b in tool.blocks(session)):
                    break
                time.sleep(.05)
            self.assertFalse(any(b["block_id"] == menu["block_id"] for b in tool.blocks(session)))
        finally:
            tool.api(session, "session.destroy")


if __name__ == "__main__":
    unittest.main()
