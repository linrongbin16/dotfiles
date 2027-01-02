import argparse
import os
import sys
import tempfile
from collections.abc import Callable, Iterator, Sequence
from contextlib import contextmanager
from pathlib import Path

type ProxyEnv = dict[str, str]

PROXY_KEYS = ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY")
UNIX_KEYS = PROXY_KEYS + tuple(name.lower() for name in PROXY_KEYS)
DEFAULT_PORT = 29873
DEFAULT_NO_PROXY = "localhost,127.0.0.1,::1,[::1]"
BIN_DIR = Path(__file__).resolve().parent
NO_PROXY_CONFIG_PATH = BIN_DIR / "no_proxy.txt"
PROXY_LOCK_PATH = BIN_DIR / ".proxy.lock"


def parse_port(value: str) -> int:
    try:
        port = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("port must be an integer") from None
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError("port must be between 1 and 65535")
    return port


def read_no_proxy() -> str:
    try:
        return NO_PROXY_CONFIG_PATH.read_text(encoding="utf-8-sig").strip() or DEFAULT_NO_PROXY
    except FileNotFoundError:
        return DEFAULT_NO_PROXY


@contextmanager
def staged_file(path: Path) -> Iterator[Path]:
    PROXY_LOCK_PATH.touch(exist_ok=False)
    try:
        with tempfile.TemporaryDirectory(dir=path.parent) as temp:
            yield Path(temp) / path.name
    finally:
        PROXY_LOCK_PATH.unlink(missing_ok=True)


def parse_args() -> argparse.Namespace:
    set_help = f"'proxy set' reads the comma-separated NO_PROXY value from {NO_PROXY_CONFIG_PATH.name}."
    parser = argparse.ArgumentParser(
        prog="proxy",
        description="Show or set global proxy environment variables.",
        epilog=set_help,
    )
    sub = parser.add_subparsers(dest="command")
    sub.add_parser(
        "status",
        aliases=["stat"],
        help="show current HTTP_PROXY, HTTPS_PROXY, ALL_PROXY, NO_PROXY",
    ).set_defaults(command="status")
    set_parser = sub.add_parser(
        "set",
        aliases=["s"],
        help="set global proxy environment variables",
        description=set_help,
    )
    set_parser.add_argument(
        "-p",
        "--port",
        type=parse_port,
        default=DEFAULT_PORT,
        help=f"local HTTP proxy port (default: {DEFAULT_PORT})",
    )
    set_parser.set_defaults(command="set")
    sub.add_parser(
        "clear",
        aliases=["c"],
        help="clear global proxy environment variables",
    ).set_defaults(command="clear")

    args = parser.parse_args()
    if args.command is None:
        parser.print_help()
        parser.exit()
    return args


def main(
    keys: Sequence[str],
    read_env: Callable[[], ProxyEnv],
    set_env: Callable[[ProxyEnv], None],
) -> int:
    args = parse_args()
    try:
        if args.command == "status":
            persistent = read_env()
            print("Global environment variables:")
            for name in keys:
                print(f"{name}={persistent.get(name, '')}")
            print()
            print("Current shell/process environment variables:")
            for name in keys:
                print(f"{name}={os.environ.get(name, '')}")
        elif args.command == "set":
            proxy = f"http://127.0.0.1:{args.port}"
            no_proxy = read_no_proxy()
            values = {name: no_proxy if name.upper() == "NO_PROXY" else proxy for name in keys}
            set_env(values)
            print("Set global environment variables:")
            for name, value in values.items():
                print(f"{name}={value}")
        else:
            set_env({})
            print(f"Cleared global environment variables: {', '.join(keys)}")
    except (OSError, ValueError) as error:
        print(f"proxy: {error}", file=sys.stderr)
        return 1
    return 0
