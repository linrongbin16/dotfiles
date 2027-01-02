import os
import re
import sys
from pathlib import Path

from proxy_common import UNIX_KEYS, ProxyEnv, main, staged_file

ENVIRONMENT = Path("/etc/environment").resolve()
ASSIGNMENT = re.compile(r"\s*(?:export\s+)?(\w+)\s*=\s*(.*)")


def read_environment() -> tuple[ProxyEnv, str]:
    values: ProxyEnv = {}
    other_lines: list[str] = []
    if ENVIRONMENT.exists():
        with ENVIRONMENT.open(encoding="utf-8", errors="surrogateescape", newline="") as file:
            for line in file:
                match = ASSIGNMENT.match(line)
                if match and match[1] in UNIX_KEYS:
                    value = match[2].partition("#")[0].strip()
                    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                        value = value[1:-1]
                    values[match[1]] = value
                else:
                    other_lines.append(line)
    return values, "".join(other_lines)


def read_system_env() -> ProxyEnv:
    return read_environment()[0]


def set_system_env(values: ProxyEnv) -> None:
    for name, value in values.items():
        if any(char in value for char in "#'\0\n\r"):
            raise ValueError(f"{name} contains a character unsupported in /etc/environment")

    if os.geteuid() != 0:
        os.execvp("sudo", ["sudo", "--", sys.executable, "-B", __file__, *sys.argv[1:]])

    with staged_file(ENVIRONMENT) as temp:
        previous, content = read_environment()
        if not values and not previous:
            return
        if values and content and not content.endswith("\n"):
            content += "\n"
        for name, value in values.items():
            if not re.fullmatch(r"[\w:/.,@%+\[\]=-]*", value):
                value = f"'{value}'"
            content += f"{name}={value}\n"

        temp.write_bytes(content.encode("utf-8", errors="surrogateescape"))
        if ENVIRONMENT.exists():
            original = ENVIRONMENT.stat()
            os.chown(temp, original.st_uid, original.st_gid)
            temp.chmod(original.st_mode)
        else:
            temp.chmod(0o644)
        temp.replace(ENVIRONMENT)


if __name__ == "__main__":
    raise SystemExit(main(UNIX_KEYS, read_system_env, set_system_env))
