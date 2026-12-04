"""Sharpness nudge/restore regression tests; never write to real hardware."""
import sys
import unittest
from pathlib import Path
from unittest.mock import patch, call
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import samsung_ipc as ipc


class RefreshSharpnessTests(unittest.TestCase):
    def test_restore_requested_target_including_boundaries(self):
        for target, temporary in [(10, 9), (0, 1), (20, 19)]:
            with self.subTest(target=target), \
                 patch.object(ipc, "set_sharpness") as write, \
                 patch.object(ipc, "get_sharpness", return_value=target), \
                 patch.object(ipc.time, "sleep"):
                self.assertEqual(ipc.refresh_sharpness(target), target)
                self.assertEqual(write.call_args_list, [call(temporary), call(target)])

    def test_first_write_timeout_still_attempts_restore(self):
        with patch.object(ipc, "set_sharpness", side_effect=[ipc.IPCError("timeout"), 10]) as write:
            with self.assertRaisesRegex(ipc.IPCError, "timeout"):
                ipc.refresh_sharpness(10)
            self.assertEqual(write.call_args_list, [call(9), call(10)])

    def test_restore_failure_names_target(self):
        with patch.object(ipc, "set_sharpness", side_effect=[9, ipc.IPCError("offline")]), \
             patch.object(ipc.time, "sleep"):
            with self.assertRaisesRegex(ipc.IPCError, "Không khôi phục.*10"):
                ipc.refresh_sharpness(10)

    def test_readback_mismatch_is_not_success(self):
        with patch.object(ipc, "set_sharpness"), \
             patch.object(ipc, "get_sharpness", return_value=9), \
             patch.object(ipc.time, "sleep"):
            with self.assertRaisesRegex(ipc.IPCError, "Chưa xác nhận"):
                ipc.refresh_sharpness(10)

    def test_invalid_target_never_writes(self):
        with patch.object(ipc, "set_sharpness") as write:
            for target in [-1, 21]:
                with self.assertRaises(ipc.IPCError):
                    ipc.refresh_sharpness(target)
            write.assert_not_called()


class SavedSharpnessTests(unittest.TestCase):
    def test_matching_level_skips_write(self):
        with patch.object(ipc, "HOST", "monitor"), \
             patch.object(ipc, "get_sharpness", return_value=0), \
             patch.object(ipc, "set_sharpness") as write:
            self.assertEqual(ipc.restore_sharpness(0, "monitor"), 0)
            write.assert_not_called()

    def test_changed_level_is_written_and_verified(self):
        with patch.object(ipc, "HOST", "monitor"), \
             patch.object(ipc, "get_sharpness", side_effect=[6, 20]), \
             patch.object(ipc, "set_sharpness") as write:
            self.assertEqual(ipc.restore_sharpness(20, "monitor"), 20)
            write.assert_called_once_with(20)

    def test_new_host_is_never_written(self):
        with patch.object(ipc, "HOST", "new-monitor"), \
             patch.object(ipc, "set_sharpness") as write:
            with self.assertRaises(ipc.IPCError):
                ipc.restore_sharpness(10, "old-monitor", force=True)
            write.assert_not_called()

    def test_write_echo_does_not_verify_target(self):
        with patch.object(ipc, "HOST", "monitor"), \
             patch.object(ipc, "get_sharpness", return_value=5), \
             patch.object(ipc, "set_sharpness", return_value=10):
            with self.assertRaisesRegex(ipc.IPCError, "5.*10"):
                ipc.restore_sharpness(10, "monitor", force=True)
