import platform
import re
import subprocess


def _windows_power():
    import ctypes

    class PowerStatus(ctypes.Structure):
        _fields_ = [(key, ctypes.c_ubyte) for key in
                    ('ac', 'flags', 'percent', 'system')] + [
                        ('remaining', ctypes.c_uint32), ('full', ctypes.c_uint32)]

    status = PowerStatus()
    if not ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(status)):
        return None, None
    percent = status.percent if status.percent <= 100 and status.flags != 128 else None
    plugged = status.ac == 1 if status.ac in (0, 1) else None
    return percent, plugged


def _mac_power():
    try:
        output = subprocess.run(
            ['/usr/bin/pmset', '-g', 'batt'], capture_output=True,
            text=True, timeout=2, check=True).stdout
        match = re.search(r'(\d{1,3})%', output)
        percent = int(match.group(1)) if match else None
        plugged = "'AC Power'" in output
        return percent if percent is not None and percent <= 100 else None, plugged
    except (OSError, subprocess.SubprocessError):
        return None, None


def read_power():
    if platform.system() == 'Windows':
        return _windows_power()
    if platform.system() == 'Darwin':
        return _mac_power()
    return None, None
