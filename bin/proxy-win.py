import ctypes
import sys
import winreg

from proxy_common import PROXY_KEYS, main


def broadcast_env_change():
    hwnd_broadcast = 0xFFFF
    wm_settingchange = 0x001A
    smto_abortifhung = 0x0002
    sent = ctypes.windll.user32.SendMessageTimeoutW(
        hwnd_broadcast,
        wm_settingchange,
        0,
        ctypes.c_wchar_p("Environment"),
        smto_abortifhung,
        5000,
        None,
    )
    if not sent:
        print("Warning: Windows failed to broadcast the environment change.", file=sys.stderr)


def set_user_env(values):
    with winreg.OpenKey(
        winreg.HKEY_CURRENT_USER, "Environment", 0, winreg.KEY_SET_VALUE
    ) as key:
        for name in PROXY_KEYS:
            value = values.get(name)
            if value is None:
                try:
                    winreg.DeleteValue(key, name)
                except FileNotFoundError:
                    pass
            else:
                winreg.SetValueEx(key, name, 0, winreg.REG_SZ, value)
    broadcast_env_change()


def read_persistent_env(name):
    for root in (winreg.HKEY_CURRENT_USER, winreg.HKEY_LOCAL_MACHINE):
        subkey = (
            "Environment"
            if root == winreg.HKEY_CURRENT_USER
            else r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
        )
        try:
            with winreg.OpenKey(root, subkey) as key:
                value, _ = winreg.QueryValueEx(key, name)
                return value
        except FileNotFoundError:
            continue
    return ""


def read_user_env():
    return {name: read_persistent_env(name) for name in PROXY_KEYS}


if __name__ == "__main__":
    raise SystemExit(main(PROXY_KEYS, read_user_env, set_user_env))
