import os
import plistlib
import subprocess
from pathlib import Path

from proxy_common import UNIX_KEYS, main, staged_file

LABEL = "local.dotfiles.proxy"
AGENT = Path.home() / "Library" / "LaunchAgents" / f"{LABEL}.plist"
LAUNCHCTL = "/bin/launchctl"


def read_user_env():
    if not AGENT.exists():
        return {}
    with AGENT.open("rb") as file:
        return plistlib.load(file)["EnvironmentVariables"]


def write_agent(path, values):
    # The login job passes values as data, including any shell metacharacters.
    commands = [f'{LAUNCHCTL} setenv {name} "${name}"' for name in UNIX_KEYS]
    agent = {
        "Label": LABEL,
        "RunAtLoad": True,
        "EnvironmentVariables": values,
        "ProgramArguments": ["/bin/sh", "-ec", "\n".join(commands)],
    }
    path.write_bytes(plistlib.dumps(agent))
    path.chmod(0o600)


def get_session_value(name):
    result = subprocess.run([LAUNCHCTL, "getenv", name], stdout=subprocess.PIPE, text=True)
    if result.returncode not in (0, 1):
        raise OSError(f"launchctl getenv failed for {name}")
    return result.stdout.rstrip("\n") if result.stdout else None


def set_session_value(name, value):
    args = ["unsetenv", name] if value is None else ["setenv", name, value]
    if subprocess.run([LAUNCHCTL, *args]).returncode:
        raise OSError(f"launchctl {args[0]} failed for {name}")


def set_user_env(values):
    if os.geteuid() == 0:
        raise ValueError("run proxy as the logged-in macOS user")
    AGENT.parent.mkdir(parents=True, exist_ok=True)
    with staged_file(AGENT) as temp:
        if values:
            write_agent(temp, values)
        changed = {}
        try:
            for name in UNIX_KEYS:
                previous = get_session_value(name)
                if previous != values.get(name):
                    set_session_value(name, values.get(name))
                    changed[name] = previous
            if values:
                temp.replace(AGENT)
            else:
                AGENT.unlink(missing_ok=True)
        except (OSError, ValueError):
            for name, previous in changed.items():
                set_session_value(name, previous)
            raise


if __name__ == "__main__":
    raise SystemExit(main(UNIX_KEYS, read_user_env, set_user_env))
