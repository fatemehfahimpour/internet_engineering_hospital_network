import re
import telnetlib
import requests
import base64

from getpass import getpass
from pathlib import Path
import io
import tarfile

# Fatemeh's Host: 192.168.24.128
GNS3_HOST = "192.168.216.128"
BASE_URL = f"http://{GNS3_HOST}/v3"
headers = {}


def authenticate(username, password):
    print("=" * 45)
    print("GNS3 Authentication")
    print("=" * 45)

    # username = input("Username: ").strip()
    # password = getpass("Password: ")
    url = f"{BASE_URL}/access/users/authenticate"
    credentials = {"username": username, "password": password}

    print("\nAuthenticating...")
    response = requests.post(url, json=credentials, timeout=10, allow_redirects=False)
    if response.status_code in (400, 401, 403):
        raise SystemExit("Authentication failed. Check your username and password.")
    if response.status_code == 422:
        raise SystemExit("Authentication request format is invalid. Check Swagger.")
    response.raise_for_status()
    token = response.json().get("access_token")
    if not token:
        raise SystemExit("Access token not found!")
    print("Authentication successful!")
    print("Access token received successfully!")
    return token


def get_projects():
    response = requests.get(f"{BASE_URL}/projects", headers=headers, timeout=10)
    response.raise_for_status()
    return response.json()


def get_nodes(project_id):
    response = requests.get(
        f"{BASE_URL}/projects/{project_id}/nodes", headers=headers, timeout=10
    )
    response.raise_for_status()
    return response.json()


def connect_to_linux(host, port, setup_path="Linux-C"):
    print(f"\nConnecting to {host}:{port} ...")
    script_path = Path(__file__).resolve().parent / setup_path / "setup.sh"
    if not script_path.exists():
        print(f"setup.sh not found: {script_path}")
        return

    script = script_path.read_text(encoding="utf-8-sig")
    script = script.replace("\r\n", "\n")
    encoded_script = base64.b64encode(script.encode("utf-8")).decode("ascii")

    with telnetlib.Telnet(host, port, timeout=10) as tn:
        print("Telnet connected successfully!")
        tn.write(b"\r\n")
        prompt = re.compile(rb"localhost:[^\r\n]*#")
        index, match, output = tn.expect(
            [prompt, re.compile(rb"login: *$"), re.compile(rb"Password: *$")],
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
        for i in range(0, len(encoded_script), 300):
            chunk = encoded_script[i:i + 300]
            command = f"echo '{chunk}' >> /tmp/setup.b64"
            tn.write((command + "\r\n").encode())
            index, _, _ = tn.expect([prompt], timeout=10)
            if index == -1:
                print("Upload timeout!")
                return

        print("Running setup.sh ...")
        # Linux-B/setup.sh expects LAN and NAT as positional arguments.
        args = " eth0 eth1" if setup_path == "Linux-B" else ""
        command = (
            "base64 -d /tmp/setup.b64 > /tmp/setup.sh "
            f"&& sh -e /tmp/setup.sh{args}; "
            "echo __SETUP_EXIT__:$?"
        )
        tn.write((command + "\r\n").encode())
        index, match, output = tn.expect(
            [re.compile(rb"__SETUP_EXIT__:(\d+)\r?\n")], timeout=600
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

        deploy_tcp(tn, prompt)


def deploy_tcp(tn, prompt):
    tcp_dir = Path(__file__).resolve().parent.parent / "TCP"

    if not tcp_dir.is_dir():
        print(f"TCP directory not found: {tcp_dir}")
        return

    print("\nPreparing TCP files...")

    archive = io.BytesIO()

    with tarfile.open(fileobj=archive, mode="w:gz") as tar:
        for item in tcp_dir.iterdir():
            tar.add(item, arcname=item.name)

    encoded = base64.b64encode(archive.getvalue()).decode("ascii")

    tn.write(b"mkdir -p ~/TCP && : > /tmp/tcp.tar.gz.b64\r\n")
    index, _, output = tn.expect([prompt], timeout=10)

    if index == -1:
        print("Cannot prepare TCP directory.")
        return

    print("Uploading TCP files...")

    for i in range(0, len(encoded), 300):
        chunk = encoded[i:i + 300]
        tn.write(f"echo '{chunk}' >> /tmp/tcp.tar.gz.b64\r\n".encode())
        index, _, _ = tn.expect([prompt], timeout=10)

        if index == -1:
            print("TCP upload timeout!")
            return

    command = (
        "find ~/TCP -mindepth 1 -maxdepth 1 -exec rm -rf {} + && "
        "base64 -d /tmp/tcp.tar.gz.b64 | tar -xzf - -C ~/TCP && "
        "rm -f /tmp/tcp.tar.gz.b64 && "
        "echo __TCP_DEPLOY_DONE__"
    )

    tn.write((command + "\r\n").encode())

    index, _, output = tn.expect(
        [re.compile(rb"__TCP_DEPLOY_DONE__")],
        timeout=60
    )

    if index == -1:
        print("TCP deployment failed!")
        print(output.decode(errors="replace"))
        return

    print("TCP files deployed successfully!")


def main(linux_name):
    setup_path = f"Linux-{linux_name}"
    node_name = f"Alpine-{setup_path}"

    try:
        token = authenticate("admin", "admin")
        headers["Authorization"] = f"Bearer {token}"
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
                if node["name"].lower() == node_name.lower():
                    targets.append(node)

        if len(targets) != 1:
            print(f"Expected exactly one {node_name}.")
            print("Found:", len(targets))
            return

        node = targets[0]
        print("Name:", node["name"])
        print("Status:", node["status"])
        print("Console Type:", node["console_type"])
        print("Console Port:", node["console"])
        print("Console Host:", node.get("console_host"))
        print("-" * 45)

        if node["status"] != "started":
            print(f"Linux {linux_name} is not running!")
        elif node["console_type"] != "telnet":
            print("Console type is not Telnet!")
        else:
            host = node.get("console_host")
            port = node["console"]
            if host in (None, "", "0.0.0.0", "127.0.0.1", "localhost", "::"):
                host = GNS3_HOST
            connect_to_linux(host, port, setup_path)

    except requests.exceptions.RequestException as e:
        print("API Error:", e)
    except Exception as e:
        print("Error:", e)


if __name__ == "__main__":
    # main(linux_name='C')
    main(linux_name='B')
    # main(linux_name='A')

