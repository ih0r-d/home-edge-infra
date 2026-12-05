
#!/usr/bin/env python3

import argparse
import hashlib
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path


USERS = (
    "homeassistant",
    "zigbee2mqtt",
    "healthcheck",
)


def atomic_write(path, content, mode, gid=0):
    fd, temporary = tempfile.mkstemp(
        prefix=f".{path.name}.",
        dir=path.parent,
    )

    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchown(stream.fileno(), 0, gid)
            os.fchmod(stream.fileno(), mode)
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())

        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def read_credentials(secrets_dir):
    credentials = {}

    for username in USERS:
        path = secrets_dir / f"mqtt-{username}.password"
        password = path.read_text(encoding="utf-8").rstrip("\n")

        if not re.fullmatch(r"[A-Za-z0-9_-]{32,256}", password):
            raise ValueError(f"Invalid credential format: {username}")

        credentials[username] = password

    return credentials


def calculate_fingerprint(credentials, image):
    payload = json.dumps(
        {
            "credentials": credentials,
            "image": image,
        },
        sort_keys=True,
    ).encode("utf-8")

    return hashlib.sha256(payload).hexdigest()


def calculate_file_digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def database_is_current(password_file, state_file, fingerprint):
    if not password_file.is_file() or not state_file.is_file():
        return False

    try:
        state = json.loads(state_file.read_text(encoding="utf-8"))

        return (
            state["fingerprint"] == fingerprint
            and state["database_digest"]
            == calculate_file_digest(password_file)
        )
    except (OSError, ValueError, KeyError, TypeError):
        return False


def generate_database(credentials, image, config_dir):
    with tempfile.TemporaryDirectory(
        prefix=".mqtt-passwords-",
        dir=config_dir,
    ) as temporary:
        directory = Path(temporary)
        password_file = directory / "passwords"

        plaintext = "".join(
            f"{username}:{password}\n"
            for username, password in credentials.items()
        )

        atomic_write(
            password_file,
            plaintext.encode("utf-8"),
            0o600,
        )

        subprocess.run(
            [
                "docker",
                "run",
                "--rm",
                "--network",
                "none",
                "--user",
                "0:0",
                "--mount",
                f"type=bind,source={directory},target=/work",
                "--entrypoint",
                "mosquitto_passwd",
                image,
                "-U",
                "/work/passwords",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        database = password_file.read_bytes()
        entries = database.decode("utf-8").splitlines()

        usernames = set()

        for entry in entries:
            username, separator, password_hash = entry.partition(":")

            if not separator or not password_hash.startswith("$"):
                raise ValueError("Invalid generated password database")

            usernames.add(username)

        if usernames != set(USERS) or len(entries) != len(USERS):
            raise ValueError("Unexpected users in password database")

        return database


def main():
    parser = argparse.ArgumentParser()

    parser.add_argument("--secrets-dir", type=Path, required=True)
    parser.add_argument("--password-file", type=Path, required=True)
    parser.add_argument("--state-file", type=Path, required=True)
    parser.add_argument("--image", required=True)
    parser.add_argument("--gid", type=int, required=True)

    args = parser.parse_args()

    credentials = read_credentials(args.secrets_dir)

    fingerprint = calculate_fingerprint(
        credentials,
        args.image,
    )

    if database_is_current(
        args.password_file,
        args.state_file,
        fingerprint,
    ):
        print("unchanged")
        return

    database = generate_database(
        credentials,
        args.image,
        args.password_file.parent,
    )

    atomic_write(
        args.password_file,
        database,
        0o640,
        args.gid,
    )

    state = {
        "fingerprint": fingerprint,
        "database_digest": hashlib.sha256(database).hexdigest(),
    }

    atomic_write(
        args.state_file,
        (json.dumps(state, sort_keys=True) + "\n").encode("utf-8"),
        0o600,
    )

    print("changed")


if __name__ == "__main__":
    main()
