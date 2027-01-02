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
CONFIG_PATH = Path(__file__).resolve().parent / "proxy_config.txt"


def parse_port(value: str) -> int:
    try:
        port = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("port must be an integer") from None
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError("port must be between 1 and 65535")
    return port


def default_values(port: int) -> ProxyEnv:
    proxy = f"http://127.0.0.1:{port}"
    return {
        "HTTP_PROXY": proxy,
        "HTTPS_PROXY": proxy,
        "ALL_PROXY": proxy,
        "NO_PROXY": DEFAULT_NO_PROXY,
    }


def read_config() -> ProxyEnv:
    values: ProxyEnv = {}
    if not CONFIG_PATH.is_file():
        return values
    for line in CONFIG_PATH.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if not line or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip().lower()] = value.strip()
    return values


@contextmanager
def staged_file(path: Path) -> Iterator[Path]:
    lock = CONFIG_PATH.with_name(".proxy.lock")
    lock.touch(exist_ok=False)
    try:
        with tempfile.TemporaryDirectory(dir=path.parent) as temp:
            yield Path(temp) / path.name
    finally:
        lock.unlink(missing_ok=True)


def parse_args() -> argparse.Namespace:
    set_help = "'proxy set' uses defaults only for variables missing from proxy_config.txt."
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
        help=f"default proxy port when not set in proxy_config.txt (default: {DEFAULT_PORT})",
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
            config = read_config()
            defaults = default_values(args.port)
            values = {name: config.get(name.lower(), defaults[name.upper()]) for name in keys}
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
