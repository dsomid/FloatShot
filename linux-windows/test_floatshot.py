"""Checks that need no screen: python test_floatshot.py

Without PySide6 or mss installed, stand-ins are used so the logic can still be checked.
"""
import importlib.util
import sys
import time
import types
from pathlib import Path


class Anything:
    """Stands in for any Qt or mss name."""

    def __init__(self, *_, **__): pass
    def __getattr__(self, _): return Anything()
    def __call__(self, *_, **__): return Anything()


def stand_in(name):
    module = types.ModuleType(name)
    module.__getattr__ = lambda attr: type(attr, (Anything,), {})
    sys.modules[name] = module


if importlib.util.find_spec("PySide6") is None:
    for part in ("PySide6", "PySide6.QtCore", "PySide6.QtGui", "PySide6.QtWidgets"):
        stand_in(part)
if importlib.util.find_spec("mss") is None:
    stand_in("mss")

import numpy as np  # noqa: E402
import floatshot  # noqa: E402


class Rect:
    def __init__(self, x, y, w, h): self.v = (x, y, w, h)
    def x(self): return self.v[0]
    def y(self): return self.v[1]
    def width(self): return self.v[2]
    def height(self): return self.v[3]
    def topLeft(self): return self


class Screen:
    def __init__(self, geometry, ratio): self.g, self.r = geometry, ratio
    def geometry(self): return self.g
    def devicePixelRatio(self): return self.r


def test_second_screen_keeps_its_position():
    box = floatshot.pixel_box(Rect(2020, 50, 200, 100), Screen(Rect(1920, 0, 1280, 720), 1.5))
    assert box == {"left": 2070, "top": 75, "width": 300, "height": 150}


def test_plain_letters_are_no_shortcut():
    assert not floatshot.is_safe_shortcut("F")
    assert not floatshot.is_safe_shortcut("Shift+A")
    assert all(map(floatshot.is_safe_shortcut, ("F5", "Shift+F12", "Ctrl+Shift+2", "Alt+F")))


def record(grab_time, fail=False):
    """Records for a second with a pretend screen and video writer; returns frames, closed and recorder."""
    frames, closed = [], []

    class Writer:
        def append_data(self, frame):
            if fail:
                raise OSError("disk full")
            frames.append(frame)
        def close(self): closed.append(True)

    class Grabber:
        def __enter__(self): return self
        def __exit__(self, *_): pass
        def grab(self, _):
            time.sleep(grab_time)
            return np.zeros((2, 2, 4), np.uint8)

    v2 = types.ModuleType("imageio.v2")
    v2.get_writer = lambda *_, **__: Writer()
    imageio = types.ModuleType("imageio")
    imageio.v2 = v2
    sys.modules.update({"imageio": imageio, "imageio.v2": v2})
    floatshot.mss = types.SimpleNamespace(mss=Grabber)
    recorder = object.__new__(floatshot.Recorder)
    recorder.box, recorder.path, recorder.error = {}, Path("x.mp4"), None
    recorder.stop_flag = floatshot.threading.Event()
    recorder.thread = floatshot.threading.Thread(target=recorder._run)
    recorder.thread.start()
    time.sleep(1)
    return frames, closed, recorder


def test_slow_computer_keeps_the_right_speed():
    for grab_time in (0.001, 0.1):
        frames, closed, recorder = record(grab_time)
        recorder.stop()
        assert 26 <= len(frames) <= 34, (grab_time, len(frames))
        assert closed


def test_failed_recording_is_reported():
    _, closed, recorder = record(0.001, fail=True)
    try:
        recorder.stop()
    except OSError:
        assert closed
    else:
        raise AssertionError("the error was swallowed")


if __name__ == "__main__":
    for name, test in list(globals().items()):
        if name.startswith("test_"):
            test()
            print("ok   ", name[5:].replace("_", " "))
