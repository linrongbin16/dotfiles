import argparse
import ctypes
import os
import sys
import winreg
from pathlib import Path

PROXY_KEYS = ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY")
DEFAULT_PORT = 7892
DEFAULT_NO_PROXY = "localhost,127.0.0.1,::1,[::1]"
CONFIG_PATH = Path(__file__).resolve().parent / "proxy_config.txt"


def parse_port(value):
    try:
        port = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("port must be an integer") from None
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError("port must be between 1 and 65535")
    return port


def default_values(port):
    proxy = f"http://127.0.0.1:{port}"
    return {
        "HTTP_PROXY": proxy,
        "HTTPS_PROXY": proxy,
        "ALL_PROXY": proxy,
        "NO_PROXY": DEFAULT_NO_PROXY,
    }


def read_config():
    values = {}
    if not CONFIG_PATH.is_file():
        return values
    for line in CONFIG_PATH.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if not line or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip().lower()] = value.strip()
    return values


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
        for name, value in values.items():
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


def cmd_status(_args):
    print("Persistent environment variables:")
    for name in PROXY_KEYS:
        print(f"{name}={read_persistent_env(name)}")
    print()
    print("Current shell/process environment variables:")
    for name in PROXY_KEYS:
        print(f"{name}={os.environ.get(name, '')}")


def cmd_set(args):
    config = read_config()
    defaults = default_values(args.port)
    values = {}
    for name in PROXY_KEYS:
        value = config.get(name.lower())
        values[name] = value if value is not None else defaults[name]
    set_user_env(values)
    print("Set user environment variables:")
    for name, value in values.items():
        print(f"{name}={value}")


def cmd_clear(_args):
    set_user_env({name: None for name in PROXY_KEYS})
    print(f"Cleared user environment variables: {', '.join(PROXY_KEYS)}")


def main():
    set_help = "'proxy set' uses defaults only for variables missing from proxy_config.txt."
    parser = argparse.ArgumentParser(
        prog="proxy",
        description="Show or set user proxy environment variables.",
        epilog=set_help,
    )
    sub = parser.add_subparsers(dest="command")
    sub.add_parser(
        "status",
        aliases=["stat"],
        help="show current HTTP_PROXY, HTTPS_PROXY, ALL_PROXY, NO_PROXY",
    ).set_defaults(func=cmd_status)
    set_parser = sub.add_parser(
        "set",
        aliases=["s"],
        help="set user proxy environment variables",
        description=set_help,
    )
    set_parser.add_argument(
        "-p",
        "--port",
        type=parse_port,
        default=DEFAULT_PORT,
        help=f"default proxy port when not set in proxy_config.txt (default: {DEFAULT_PORT})",
    )
    set_parser.set_defaults(func=cmd_set)
    sub.add_parser(
        "clear",
        aliases=["c"],
        help="clear user proxy environment variables",
    ).set_defaults(func=cmd_clear)

    args = parser.parse_args()
    if not hasattr(args, "func"):
        parser.print_help()
        return 0
    args.func(args)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
