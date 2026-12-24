"""Exercise display and HDMI-CEC setup without touching real hardware."""
from contextlib import redirect_stderr, redirect_stdout
import errno
import io
import json
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import Mock, patch


class KioskLauncherTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.backlights = self.root / "backlights"
        self.backlights.mkdir()
        self.drm = self.root / "drm"
        self.drm.mkdir()
        self.module = runpy.run_path(
            str(Path(__file__).resolve().parents[1] / "packaging/kiosk/kalinka-kiosk-ctl")
        )
        self.state = self.module["prepare"].__globals__
        self.state["RUN_DIR"] = str(self.root)
        self.state["BACKLIGHT_DIR"] = self.backlights
        self.state["DRM_DIR"] = self.drm
        self.state["SCREENS_SEEN"] = self.root / "screens.json"
        self.state["TV_POWER"] = self.root / "tv.json"
        # Only the screen tests use the real check.
        self.drawn_screen = self.state["_screen"]
        self.state["_screen"] = lambda: ("card1-DSI-1", False)
        self.active_tty = self.root / "active"
        self.state["ACTIVE_TTY"] = self.active_tty
        self.state["VT_STATE"] = self.root / "vt.json"
        self.state["VC_DIR"] = self.root
        # Even a broken test must never open a real host virtual console.
        self.state["_open_vt"] = lambda n: (self.root / f"tty{n}").open("ab")

    def simulate_console(self, initial="tty1", busy_releases=0):
        self.active_tty.write_text(initial)
        modes = {63: 1, 62: 3}

        def ioctl(tty, request, arg):
            nonlocal busy_releases
            number = int(Path(tty.name).name.removeprefix("tty"))
            if request == self.state["KDGKBMODE"]:
                (self.root / f"vcs{number}").touch()
                return struct.pack("i", modes[number])
            if request == self.state["KDSKBMODE"]:
                modes[number] = arg
            elif request == self.state["VT_ACTIVATE"]:
                self.active_tty.write_text(f"tty{arg}")
            elif request == self.state["VT_WAITACTIVE"]:
                self.assertEqual(self.active_tty.read_text(), f"tty{arg}")
            elif request == self.state["VT_DISALLOCATE"]:
                self.assertEqual(number, 0)
                self.assertNotEqual(self.active_tty.read_text(), f"tty{arg}")
                if busy_releases:
                    busy_releases -= 1
                    raise OSError(errno.EBUSY, "tty teardown pending")
                (self.root / f"vcs{arg}").unlink(missing_ok=True)
            else:
                self.fail(f"unexpected console ioctl {request}")
            return 0

        self.enterContext(patch.object(self.module["fcntl"], "ioctl", side_effect=ioctl))
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        return modes

    def test_kiosk_mutes_its_own_vt_and_returns_to_original_on_stop(self):
        modes = self.simulate_console("tty3", busy_releases=1)
        (self.root / "vcs63").touch()  # This one belongs to someone else.
        self.module["prepare"]()
        self.assertEqual(self.active_tty.read_text(), "tty62")
        self.assertEqual(modes, {63: 1, 62: self.state["K_OFF"]})
        self.module["restore_display"]()
        self.assertEqual(self.active_tty.read_text(), "tty3")
        self.assertEqual(modes, {63: 1, 62: 3})
        self.assertFalse((self.root / "vcs62").exists())
        self.assertTrue((self.root / "vcs63").exists())
        self.assertFalse(self.state["VT_STATE"].exists())

    def test_restore_respects_a_later_console_switch(self):
        modes = self.simulate_console()
        self.module["prepare"]()
        self.active_tty.write_text("tty2")
        self.module["restore_display"]()
        self.module["restore_display"]()
        self.assertEqual(self.active_tty.read_text(), "tty2")
        self.assertEqual(modes[63], 1)

    def test_failed_activation_can_restore_and_start_again(self):
        modes = self.simulate_console()
        with patch.dict(self.state, {"_switch_vt": Mock(side_effect=OSError("busy"))}):
            with self.assertRaises(SystemExit) as failed:
                self.module["prepare"]()
        self.assertEqual(failed.exception.code, 255)
        self.assertEqual(modes[63], self.state["K_OFF"])
        self.module["prepare"]()
        self.assertEqual(self.active_tty.read_text(), "tty63")
        self.module["restore_display"]()
        self.assertEqual(self.active_tty.read_text(), "tty1")
        self.assertEqual(modes[63], 1)

    def test_partial_prepare_releases_vt_if_saving_its_mode_fails(self):
        modes = self.simulate_console()
        save = self.state["_save_console"]

        def fail_second_save(state):
            if state["mode"] is not None:
                raise OSError(errno.ENOSPC, "no space left")
            save(state)

        with patch.dict(self.state, {"_save_console": fail_second_save}):
            with self.assertRaises(SystemExit):
                self.module["prepare"]()
        self.module["restore_display"]()
        self.assertEqual(self.active_tty.read_text(), "tty1")
        self.assertEqual(modes[63], 1)
        self.assertFalse((self.root / "vcs63").exists())

    def connector(self, name, size_cm=None, status="connected"):
        connector = self.drm / name
        connector.mkdir()
        (connector / "status").write_text(status + "\n")
        if size_cm is not None:
            edid = bytearray(128)
            edid[:8] = bytes.fromhex("00 ff ff ff ff ff ff 00")
            edid[21:23] = bytes(size_cm)
            edid[-1] = -sum(edid) % 256
            (connector / "edid").write_bytes(edid)
        return connector

    def test_reports_tv_size_without_overriding_flutter_display_metrics(self):
        self.connector("card1-HDMI-A-1", (121, 68))
        self.connector("card1-HDMI-A-2", status="disconnected")
        self.state["_overrides"] = lambda: {
            "base_config.display.enabled": True, "base_config.display.rotation": "90",
        }
        self.module["prepare"]()
        with patch.dict(self.module["os"].environ, {"KALINKA_KIOSK_VIDEOMODE": ""}), \
                patch.object(self.module["os"], "execve") as launch:
            self.module["run"]()
        binary, args, env = launch.call_args.args
        self.assertEqual(args, [binary, "--release", "--rotation", "90", self.state["BUNDLE"]])
        self.assertAlmostEqual(float(env["KALINKA_DISPLAY_DIAGONAL_INCHES"]), 54.64, delta=0.1)

    def test_explicit_video_mode_is_passed_with_the_configured_rotation(self):
        self.state["_overrides"] = lambda: {
            "base_config.display.enabled": True, "base_config.display.rotation": "90",
        }
        self.module["prepare"]()
        with patch.dict(self.module["os"].environ, {"KALINKA_KIOSK_VIDEOMODE": "1920x1080@60"}), \
                patch.object(self.module["os"], "execve") as launch:
            self.module["run"]()
        binary, args, _ = launch.call_args.args
        self.assertEqual(args, [binary, "--release", "--rotation", "90",
                                "--videomode", "1920x1080@60", self.state["BUNDLE"]])

    def test_a_profile_bundle_starts_its_engine_with_a_known_service_port(self):
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        bundle = self.root / "bundle"
        bundle.mkdir()
        (bundle / "profile").touch()
        self.state["BUNDLE"] = str(bundle)
        self.module["prepare"]()
        with patch.object(self.module["os"], "execve") as launch:
            self.module["run"]()
        _, args, _ = launch.call_args.args
        self.assertEqual(args[1], "--profile")
        self.assertNotIn("--release", args)
        # What follows the bundle goes to the engine.
        self.assertEqual(args[-2:], [str(bundle), "--vm-service-port=8181"])

    def test_missing_invalid_or_ambiguous_edid_uses_flutter_density(self):
        panel = self.connector("card1-DSI-1")
        diagonal = self.module["_display_diagonal_inches"]
        self.assertIsNone(diagonal())
        tv = self.connector("card1-HDMI-A-1", (121, 68))
        self.assertIsNone(diagonal())
        (panel / "status").write_text("disconnected\n")
        edid = tv / "edid"
        data = bytearray(edid.read_bytes())
        data[22] = 0
        data[-1] = -sum(data[:-1]) % 256
        edid.write_bytes(data)
        self.assertIsNone(diagonal())
        data[22] = 68  # The dimensions now disagree with the checksum.
        edid.write_bytes(data)
        self.assertIsNone(diagonal())

    def screen(self, name, connector_id, edid=b""):
        connector = self.connector(name)
        (connector / "connector_id").write_text(f"{connector_id}\n")
        (connector / "edid").write_bytes(edid)
        return connector

    def tv_power(self, power, connector=35):
        self.state["TV_POWER"].write_text(json.dumps([{"connector": [1, connector],
                                                       "power": power}]))

    def test_any_connected_screen_starts_but_a_tv_that_lost_its_edid_sleeps(self):
        self.assertIsNone(self.drawn_screen())
        tv = self.screen("card1-HDMI-A-1", 35)  # Some screens never send an EDID.
        self.screen("card1-Writeback-1", 61).joinpath("status").write_text("unknown\n")
        self.assertEqual(self.drawn_screen(), ("card1-HDMI-A-1", False))
        (tv / "edid").write_bytes(bytes(256))
        self.assertEqual(self.drawn_screen(), ("card1-HDMI-A-1", True))
        (tv / "edid").write_bytes(b"")  # A TV in standby withholds it.
        self.assertIsNone(self.drawn_screen())
        (tv / "status").write_text("disconnected\n")
        self.assertIsNone(self.drawn_screen())
        (tv / "status").write_text("connected\n")  # Another screen, maybe.
        self.assertEqual(self.drawn_screen(), ("card1-HDMI-A-1", False))

    def test_a_tv_in_cec_standby_sleeps_even_beside_a_panel(self):
        tv = self.screen("card1-HDMI-A-1", 35, bytes(256))
        self.tv_power("standby")
        self.assertIsNone(self.drawn_screen())
        self.tv_power("standby", connector=44)
        self.assertEqual(self.drawn_screen(), ("card1-HDMI-A-1", True))
        self.tv_power("standby")
        self.screen("card1-DSI-1", 75)  # flutter-pi would still draw on the TV.
        self.assertIsNone(self.drawn_screen())
        (tv / "status").write_text("disconnected\n")
        self.assertEqual(self.drawn_screen(), ("card1-DSI-1", False))

    def sync(self, during=None):
        """Run sync; return its systemctl commands, minus "systemctl", and its log."""
        with patch.object(self.module["subprocess"], "run", side_effect=during) as systemctl, \
                redirect_stdout(io.StringIO()) as log:
            self.module["sync"]()
        return [call.args[0][1:] for call in systemctl.call_args_list], log.getvalue()

    def test_display_stops_while_the_tv_sleeps_and_starts_when_it_wakes(self):
        self.simulate_console()
        self.state["_screen"] = self.drawn_screen
        unit, cec = self.state["UNIT"], self.state["CEC_UNIT"]
        self.screen("card1-HDMI-A-1", 35, bytes(256))
        self.assertEqual(self.sync()[0], [["start", cec], ["restart", unit]])
        self.module["prepare"]()
        self.tv_power("standby")
        commands, log = self.sync()
        self.assertEqual(commands, [["start", cec], ["stop", unit]])
        self.assertIn("waiting for one", log)
        self.module["restore_display"]()  # The stop's ExecStopPost.
        with self.assertRaises(SystemExit) as skipped:
            self.module["prepare"]()  # A crash restart while the TV sleeps.
        self.assertEqual(skipped.exception.code, 1)
        self.assertEqual(self.active_tty.read_text(), "tty1")
        self.tv_power("on")
        self.assertEqual(self.sync()[0], [["start", cec], ["start", unit]])
        self.state["_overrides"] = lambda: {"base_config.display.enabled": False}
        self.assertEqual(self.sync()[0], [["stop", unit, cec]])

    def test_a_tv_waking_during_sync_is_not_missed(self):
        self.state["_screen"] = self.drawn_screen
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        self.screen("card1-HDMI-A-1", 35, bytes(256))
        self.tv_power("standby")

        def wake_while_stopping(command, check):
            if command[1] == "stop":
                self.tv_power("on")

        commands, _ = self.sync(during=wake_while_stopping)
        unit, cec = self.state["UNIT"], self.state["CEC_UNIT"]
        self.assertEqual(commands, [["start", cec], ["stop", unit],
                                    ["start", cec], ["restart", unit]])

    def test_a_panel_beside_a_sleeping_tv_starts_and_follows_the_tv(self):
        self.simulate_console()
        self.state["_screen"] = self.drawn_screen
        tv = self.screen("card1-HDMI-A-1", 35)  # Off since boot: no EDID yet.
        self.screen("card1-DSI-1", 75)

        def display():
            return self.sync()[0][-1][0]

        self.assertEqual(display(), "restart")
        self.module["prepare"]()  # flutter-pi takes the TV, at a fallback mode.
        self.assertEqual(display(), "start")
        (tv / "edid").write_bytes(bytes(256))
        commands, log = self.sync()
        self.assertEqual(commands[-1][0], "restart")
        self.assertIn("for card1-HDMI-A-1", log)
        self.module["prepare"]()
        self.assertEqual(display(), "start")
        (tv / "status").write_text("disconnected\n")
        self.assertEqual(display(), "restart")  # Onto the panel.

    def test_cec_helper_restarts_for_the_port_the_display_moved_to(self):
        self.state["_screen"] = self.drawn_screen
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        self.screen("card1-HDMI-A-2", 44, bytes(256))
        self.tv_power("on", connector=44)
        unit, cec = self.state["UNIT"], self.state["CEC_UNIT"]
        self.assertEqual(self.sync()[0][0], ["start", cec])
        self.screen("card1-HDMI-A-1", 35, bytes(256))  # Now the first connected.
        self.assertEqual(self.sync()[0], [["restart", cec], ["restart", unit]])
        self.state["TV_POWER"].unlink()  # Following nothing: it is not needed.
        self.assertEqual(self.sync()[0][0], ["start", cec])

    def test_unresolved_settings_still_start_the_display_to_retry(self):
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True,
                                            "base_config.server.interface": "wlan0"}
        unavailable = OSError(errno.EADDRNOTAVAIL, "Cannot assign requested address")
        with patch.dict(self.state, {"_interface_address": Mock(side_effect=unavailable)}), \
                redirect_stderr(io.StringIO()) as errors:
            commands, _ = self.sync()
        unit, cec = self.state["UNIT"], self.state["CEC_UNIT"]
        self.assertEqual(commands, [["start", cec], ["start", unit]])
        self.assertIn("Launch settings unavailable", errors.getvalue())

    def panel(self, name="panel", kind="raw"):
        directory = self.backlights / name
        directory.mkdir()
        (directory / "type").write_text(kind)
        control = directory / "bl_power"
        control.write_text("0")
        return control

    def test_prepare_launch_and_crash_restore(self):
        control = self.panel()
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        with patch.object(self.module["os"], "chown") as ownership:
            self.module["prepare"]()
        ownership.assert_called_once()
        self.assertTrue(control.stat().st_mode & 0o020)
        with patch.object(self.module["os"], "execve") as launch:
            self.module["run"]()
        environment = launch.call_args.args[2]
        self.assertEqual(environment["KALINKA_DISPLAY_BACKLIGHT"], str(control))
        control.write_text("4")
        self.module["restore_display"]()
        self.assertEqual(control.read_text(), "0")

    def test_prefers_firmware_backlight(self):
        self.panel("raw", "raw")
        preferred = self.panel("firmware", "firmware")
        with patch.object(self.module["os"], "chown"):
            self.module["_prepare_backlight"]()
        self.assertEqual(self.module["_backlight_state"]()[0], preferred)

    def test_no_backlight_still_launches_without_a_power_path(self):
        self.state["_overrides"] = lambda: {"base_config.display.enabled": True}
        self.module["prepare"]()
        with patch.object(self.module["os"], "execve") as launch:
            self.module["run"]()
        self.assertNotIn("KALINKA_DISPLAY_BACKLIGHT", launch.call_args.args[2])

    def test_unwritable_backlight_falls_back(self):
        self.panel()
        with patch.object(self.module["os"], "chown", side_effect=PermissionError):
            self.module["_prepare_backlight"]()
        self.assertIsNone(self.module["_backlight_state"]())

    def test_restore_never_follows_a_path_from_the_runtime_manifest(self):
        target = self.root / "unrelated"
        target.write_text("leave alone")
        (self.root / "backlight.json").write_text(json.dumps({
            "device": str(target), "power": 0,
        }))
        self.module["restore_display"]()
        self.assertEqual(target.read_text(), "leave alone")

    def test_disabled_display_does_not_touch_panel_power(self):
        self.simulate_console()
        control = self.panel()
        self.state["_overrides"] = lambda: {"base_config.display.enabled": False}
        with self.assertRaises(SystemExit) as stopped:
            self.module["prepare"]()
        self.assertEqual(stopped.exception.code, 1)
        self.assertEqual(control.read_text(), "0")
        self.assertFalse((self.root / "backlight.json").exists())
        self.assertEqual(self.active_tty.read_text(), "tty1")
        self.assertFalse(self.state["VT_STATE"].exists())


class KioskCecTest(unittest.TestCase):
    def setUp(self):
        module = runpy.run_path(str(Path(__file__).resolve().parents[1]
                                    / "packaging/kiosk/kalinka-kiosk-cec"))
        self.cec = module
        self.configure = module["configure"]
        self.source = module["PlaybackSource"]()
        self.source.set_address(0x3000, 1 << 8)
        self.first_connected_display = module["first_connected_display"]
        self.address = module["LogicalAddresses"]()
        self.driver = b"vc4_hdmi"
        self.caps = module["PLAYBACK_CAPS"] | module["CONNECTOR_INFO_CAP"]
        self.mode_error = None
        self.writes = []
        self.busy_once = False
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.marker = Path(directory.name) / "cec0"

        def ioctl(fd, request, value):
            if request == module["GET_CAPS"]:
                value.driver = self.driver
                value.capabilities = self.caps
            elif request == module["GET_CONNECTOR"]:
                value[0], value[1], value[2] = 1, 1, 52
            elif request == module["GET_ADDRESSES"]:
                module["c"].memmove(module["c"].addressof(value),
                                    module["c"].addressof(self.address),
                                    module["c"].sizeof(value))
            elif request == module["SET_MODE"]:
                self.assertEqual(value.value, module["INITIATOR_AND_FOLLOWER"])
                if self.mode_error is not None:
                    raise self.mode_error
            elif request == module["SET_ADDRESSES"]:
                if self.busy_once:
                    self.busy_once = False
                    raise OSError(errno.EBUSY, "CEC adapter busy")
                self.address = value
                self.writes.append(value.num_log_addrs)
            else:
                self.fail(f"Unexpected ioctl {request}")

        self.enterContext(patch.object(module["fcntl"], "ioctl", side_effect=ioctl))

    def test_responds_to_tv_selection_until_route_standby_or_address_changes(self):
        request = bytes.fromhex("0f 85")
        selected = bytes.fromhex("0f 86 30 00")
        active = bytes.fromhex("8f 82 30 00")
        self.assertIsNone(self.source.reply(request))
        for other in ("4f 82 10 00", "0f 86 10 00", "0f 80 30 00 10 00", "0f 36"):
            self.assertEqual(self.source.reply(selected), active)
            self.assertEqual(self.source.reply(request), active)
            self.assertIsNone(self.source.reply(bytes.fromhex(other)))
            self.assertIsNone(self.source.reply(request))
        self.assertEqual(self.source.reply(selected), active)
        self.source.set_address(0xffff, 0)
        self.assertIsNone(self.source.reply(selected))
        self.source.set_address(0x2000, 1 << 4)
        self.assertIsNone(self.source.reply(request))
        self.assertEqual(self.source.reply(bytes.fromhex("0f 86 20 00")),
                         bytes.fromhex("4f 82 20 00"))

    def test_answers_power_and_samsung_discovery_but_leaves_keys_to_linux(self):
        for query, reply in (("08 8f", "80 90 00"),
                             ("08 a0 00 00 f0 23", "80 a0 00 00 f0 24 00 80"),
                             ("08 a0 01 02 03 23", "80 00 a0 00")):
            self.assertEqual(self.source.reply(bytes.fromhex(query)), bytes.fromhex(reply))
        for frame in ("08 44 01", "08 45", "04 8f", "0f 8f", "08 00 8f 00"):
            self.assertIsNone(self.source.reply(bytes.fromhex(frame)))

    def test_configures_unplugged_adapter_once_and_releases_on_stop(self):
        self.configure(4, self.marker, release=False)
        self.assertEqual(self.address.osd_name, b"Kalinka")
        self.assertEqual(self.address.log_addr_type[0], 3)
        self.assertEqual(self.address.flags, 2)
        self.configure(4, self.marker, release=False)
        self.configure(4, self.marker, release=True)
        self.configure(4, self.marker, release=True)
        self.assertEqual(self.writes, [1, 0])

    def test_foreign_owner_and_unsupported_adapters_are_untouched(self):
        self.address.num_log_addrs = 1
        self.configure(4, self.marker, release=False)
        self.configure(4, self.marker, release=True)
        self.address.num_log_addrs = 0
        self.driver = b"other"
        self.configure(4, self.marker, release=False)
        self.driver = b"vc4_hdmi"
        self.caps = 2  # No input passthrough.
        self.configure(4, self.marker, release=False)
        self.assertEqual(self.writes, [])

    def test_replacement_role_is_preserved_on_stop(self):
        self.configure(4, self.marker, release=False)
        self.address.osd_name = b"Amplifier"
        self.configure(4, self.marker, release=True)
        self.assertEqual(self.writes, [1])

    def test_busy_setup_does_not_record_ownership_and_busy_release_retries(self):
        self.busy_once = True
        with self.assertRaises(OSError):
            self.configure(4, self.marker, release=False)
        self.assertFalse(self.marker.exists())
        self.configure(4, self.marker, release=False)
        self.busy_once = True
        self.configure(4, self.marker, release=True)
        self.assertEqual(self.writes, [1, 0])
        self.assertFalse(self.marker.exists())

    def test_cannot_claim_a_role_without_follower_mode(self):
        self.mode_error = OSError(errno.EBUSY, "Follower unavailable")
        with self.assertRaises(OSError):
            self.configure(4, self.marker, release=False)
        self.assertFalse(self.marker.exists())
        self.assertEqual(self.writes, [])

    def test_an_unregistered_address_cannot_announce_or_answer(self):
        self.source.set_address(0x3000, 1 << 15)
        self.assertIsNone(self.source.reply(bytes.fromhex("0f 86 30 00")))

    def test_registers_only_the_port_serving_the_display(self):
        drm = self.marker.parent
        for name, status, connector in [("HDMI-A-1", "disconnected", 42),
                                        ("HDMI-A-2", "connected", 52),
                                        ("DSI-1", "connected", 75)]:
            port = drm / f"card1-{name}"
            port.mkdir()
            (port / "status").write_text(status)
            (port / "connector_id").write_text(str(connector))
        self.assertEqual(self.first_connected_display(drm), (1, 52))
        self.configure(4, self.marker, release=False, display=(1, 75))
        self.assertEqual(self.writes, [])
        source = self.configure(4, self.marker, release=False, display=(1, 52))
        self.assertEqual(self.writes, [1])
        self.assertEqual(source.connector, (1, 52))

    def test_follows_the_tv_power_and_asks_while_unsure(self):
        source, ask = self.source, bytes.fromhex("80 8f")
        self.assertEqual(source.power_request(0), ask)
        self.assertIsNone(source.power_request(29))  # Every 30 s while unsure.
        source.reply(bytes.fromhex("08 90 01"))
        self.assertEqual(source.tv_power, "standby")
        self.assertEqual(source.power_request(30), ask)
        self.assertIsNone(source.power_request(39))  # Every 10 s in standby.
        for _ in range(3):  # A chatty TV may have woken: ask, but once a second.
            source.reply(bytes.fromhex("0f 85"))
        self.assertEqual(source.power_request(31), ask)
        source.reply(bytes.fromhex("0f 85"))
        self.assertIsNone(source.power_request(31.5))
        self.assertEqual(source.power_request(32), ask)
        source.reply(bytes.fromhex("08 90 00"))
        self.assertEqual(source.tv_power, "on")
        self.assertEqual(source.power_request(42), ask)
        source.reply(bytes.fromhex("0f 85"))  # Nothing to learn while it is on.
        self.assertIsNone(source.power_request(71))  # Every 30 s while on.
        source.reply(bytes.fromhex("0f 36"))  # The TV turns off.
        self.assertEqual(source.tv_power, "standby")
        source.reply(bytes.fromhex("08 90 02"))  # Still waking up.
        self.assertEqual(source.tv_power, "standby")
        self.assertEqual(source.power_request(72), ask)
        source.reply(bytes.fromhex("08 00 8f 04"))  # It won't say: unknown.
        self.assertIsNone(source.tv_power)
        source.reply(bytes.fromhex("0f 85"))  # Not asked again until due.
        self.assertIsNone(source.power_request(81))
        source.reply(bytes.fromhex("08 90 01"))
        for _ in range(2):  # Missed during a hotplug.
            source.transmitted(ask, self.cec["TX_STATUS_NACK"])
        source.reply(bytes.fromhex("08 90 01"))
        for _ in range(2):
            source.transmitted(ask, self.cec["TX_STATUS_NACK"])
        self.assertEqual(source.tv_power, "standby")
        source.transmitted(ask, self.cec["TX_STATUS_NACK"])  # No CEC TV after all.
        self.assertIsNone(source.tv_power)
        source.set_address(0xffff, 0)
        self.assertIsNone(source.power_request(100))
        source.set_address(0x3000, 1 << 8)
        self.assertEqual(source.power_request(100), ask)

    def test_reports_tv_power_only_on_change(self):
        path = self.marker.parent / "tv.json"
        source = self.cec["PlaybackSource"]((1, 35))
        report = self.cec["report_power"]
        self.enterContext(redirect_stdout(io.StringIO()))
        self.assertEqual(report(path, {}, []), [])
        self.assertFalse(path.exists())
        self.assertEqual(report(path, {4: self.cec["PlaybackSource"]()}, []), [])
        self.assertFalse(path.exists())  # A port of unknown connector isn't listed.
        reported = report(path, {4: source}, [])
        self.assertEqual(json.loads(path.read_text()), [{"connector": [1, 35], "power": None}])
        source.tv_power = "standby"
        reported = report(path, {4: source}, reported)
        self.assertEqual(json.loads(path.read_text()), [{"connector": [1, 35], "power": "standby"}])
        restarted = self.cec["PlaybackSource"]((1, 35))
        self.assertEqual(self.cec["load_power"](path, {4: restarted}), reported)
        self.assertEqual(restarted.tv_power, "standby")
        path.unlink()
        self.assertEqual(report(path, {4: source}, reported), reported)
        self.assertFalse(path.exists())
        path.write_text("not json")
        self.assertEqual(self.cec["load_power"](path, {4: restarted}), [])


if __name__ == "__main__":
    unittest.main()
