import re
import telnetlib
import requests
import base64

from getpass import getpass
from pathlib import Path

GNS3_HOST = "192.168.216.128"
BASE_URL = f"http://{GNS3_HOST}/v3"


def authenticate():
    print("=" * 45)
    print("GNS3 Authentication")
    print("=" * 45)

    username = input("Username: ").strip()
    password = getpass("Password: ")

    url = f"{BASE_URL}/access/users/authenticate"

    credentials = {
        "username": username,
        "password": password
    }

    print("\nAuthenticating...")

    response = requests.post(
        url,
        json=credentials,
        timeout=10,
        allow_redirects=False
    )

    if response.status_code in (400, 401, 403):
        raise SystemExit(
            "Authentication failed. Check your username and password."
        )

    if response.status_code == 422:
        raise SystemExit(
            "Authentication request format is invalid. Check Swagger."
        )

    response.raise_for_status()

    token = response.json().get("access_token")

    if not token:
        raise SystemExit("Access token not found!")

    print("Authentication successful!")
    print("Access token received successfully!")

    return token


# ==========================================
# Authorization Headers
# ==========================================
try:

    token = authenticate()

    headers = {
        "Authorization": f"Bearer {token}"
    }

except requests.exceptions.RequestException as e:

    print("Authentication Error:", e)
    raise SystemExit(1)


def get_projects():
    response = requests.get(
        f"{BASE_URL}/projects",
        headers=headers,
        timeout=10
    )
    response.raise_for_status()
    return response.json()


def get_nodes(project_id):
    response = requests.get(
        f"{BASE_URL}/projects/{project_id}/nodes",
        headers=headers,
        timeout=10
    )
    response.raise_for_status()
    return response.json()


def connect_to_linux(host, port, setup_path="Linux-C"):
    print(f"\nConnecting to {host}:{port} ...")

    # Find setup script
    script_path = (
            Path(__file__).resolve().parent
            / setup_path
            / "setup.sh"
    )

    if not script_path.exists():
        print("setup.sh not found!")
        return

    # Read script
    script = script_path.read_text(encoding="utf-8-sig")

    # Convert Windows line endings to Linux
    script = script.replace("\r\n", "\n")

    # Encode script
    encoded_script = base64.b64encode(
        script.encode("utf-8")
    ).decode("ascii")

    with telnetlib.Telnet(host, port, timeout=10) as tn:

        print("Telnet connected successfully!")

        tn.write(b"\r\n")

        prompt = re.compile(rb"localhost:[^\r\n]*#")

        index, match, output = tn.expect(
            [
                prompt,
                re.compile(rb"login: *$"),
                re.compile(rb"Password: *$")
            ],
            timeout=10
        )

        if index != 0:
            print(output.decode(errors="replace"))
            print("Linux shell is not ready!")
            return

        print("Linux shell detected!")

        # Prepare temporary file
        tn.write(b": > /tmp/setup.b64\r\n")

        index, _, _ = tn.expect([prompt], timeout=10)

        if index == -1:
            print("Cannot prepare temporary file.")
            return

        print("Uploading setup.sh ...")

        # Upload script in small chunks
        for i in range(0, len(encoded_script), 300):

            chunk = encoded_script[i:i + 300]

            command = f"echo '{chunk}' >> /tmp/setup.b64"

            tn.write((command + "\r\n").encode())

            index, _, _ = tn.expect([prompt], timeout=10)

            if index == -1:
                print("Upload timeout!")
                return

        print("Running setup.sh ...")

        # Decode and execute script
        command = (
            "base64 -d /tmp/setup.b64 > /tmp/setup.sh "
            "&& sh -e /tmp/setup.sh; "
            "echo __SETUP_EXIT__:$?"
        )

        tn.write((command + "\r\n").encode())

        # Wait for script completion
        index, match, output = tn.expect(
            [re.compile(rb"__SETUP_EXIT__:(\d+)\r?\n")],
            timeout=180
        )

        print(output.decode(errors="replace"))

        if index == -1:
            print("Script execution timeout!")
            return

        exit_code = int(match.group(1))

        if exit_code == 0:
            print("Configuration completed successfully!")
        else:
            print(f"Script failed with exit code: {exit_code}")


try:
    projects = get_projects()

    print("\nConnected to GNS3 successfully!")

    targets = []

    for project in projects:

        if project["status"] != "opened":
            continue

        print("\nProject:", project["name"])
        print("=" * 45)

        nodes = get_nodes(project["project_id"])

        for node in nodes:

            if node["name"].lower() == "alpine-linux-c":
                targets.append(node)

    if len(targets) != 1:

        print("Expected exactly one Alpine-Linux-C.")
        print("Found:", len(targets))

    else:

        node = targets[0]

        print("Name:", node["name"])
        print("Status:", node["status"])
        print("Console Type:", node["console_type"])
        print("Console Port:", node["console"])
        print("Console Host:", node.get("console_host"))
        print("-" * 45)

        if node["status"] != "started":

            print("Linux C is not running!")

        elif node["console_type"] != "telnet":

            print("Console type is not Telnet!")

        else:

            host = node.get("console_host")
            port = node["console"]

            if host in (
                    None,
                    "",
                    "0.0.0.0",
                    "127.0.0.1",
                    "localhost",
                    "::"
            ):
                host = GNS3_HOST

            connect_to_linux(host, port, "Linux-C")


except requests.exceptions.RequestException as e:

    print("API Error:", e)

except Exception as e:

    print("Error:", e)
