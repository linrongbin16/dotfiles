import ctypes
import sys
import winreg
from contextlib import suppress

from proxy_common import PROXY_KEYS, ProxyEnv, main

type RegistryValue = str | int | bytes | list[str] | None


def broadcast_env_change() -> None:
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


def write_env_value(
    key: winreg.HKEYType, name: str, value: RegistryValue, kind: int = winreg.REG_SZ
) -> None:
    if value is None:
        with suppress(FileNotFoundError):
            winreg.DeleteValue(key, name)
    else:
        winreg.SetValueEx(key, name, 0, kind, value)


def set_user_env(values: ProxyEnv) -> None:
    with winreg.OpenKey(
        winreg.HKEY_CURRENT_USER, "Environment", 0, winreg.KEY_QUERY_VALUE | winreg.KEY_SET_VALUE
    ) as key:
        changed: dict[str, tuple[RegistryValue, int]] = {}
        try:
            for name in PROXY_KEYS:
                previous: tuple[RegistryValue, int] = (None, winreg.REG_SZ)
                with suppress(FileNotFoundError):
                    previous = winreg.QueryValueEx(key, name)
                write_env_value(key, name, values.get(name))
                changed[name] = previous
        except (OSError, ValueError):
            for name, previous in changed.items():
                write_env_value(key, name, *previous)
            raise
    broadcast_env_change()


def read_persistent_env(name: str) -> str:
    for root in (winreg.HKEY_CURRENT_USER, winreg.HKEY_LOCAL_MACHINE):
        subkey = (
            "Environment"
            if root == winreg.HKEY_CURRENT_USER
            else r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
        )
        try:
            with winreg.OpenKey(root, subkey) as key:
                value: str = winreg.QueryValueEx(key, name)[0]
                return value
        except FileNotFoundError:
            continue
    return ""


def read_user_env() -> ProxyEnv:
    return {name: read_persistent_env(name) for name in PROXY_KEYS}


if __name__ == "__main__":
    raise SystemExit(main(PROXY_KEYS, read_user_env, set_user_env))
