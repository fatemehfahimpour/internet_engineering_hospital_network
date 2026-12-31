import json
import socket
import time
import uuid

DESTINATION = ("127.0.0.1", 6000)
HOSPITAL = "hospital-a"
TIMEOUT = 2.0


def main():
    alert = {
        "type": "ALERT",
        "alert_id": str(uuid.uuid4()),
        "incident_id": "INC-TEST-001",
        "destination": HOSPITAL,
        "priority": "HIGH",
        "instruction": "Prepare emergency room",
    }
    payload = json.dumps(alert, ensure_ascii=False).encode("utf-8")

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.sendto(payload, DESTINATION)
        print(f"SENT {alert['alert_id']}", flush=True)
        deadline = time.monotonic() + TIMEOUT

        while (remaining := deadline - time.monotonic()) > 0:
            sock.settimeout(remaining)
            try:
                data, source = sock.recvfrom(65535)
            except (socket.timeout, ConnectionResetError):
                break

            if source != DESTINATION:
                continue
            try:
                ack = json.loads(data.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                continue

            if (
                isinstance(ack, dict)
                and ack.get("type") == "ACK"
                and ack.get("alert_id") == alert["alert_id"]
                and ack.get("receiver") == HOSPITAL
            ):
                print(f"CONFIRMED {alert['alert_id']}")
                return 0

    print(f"UNCONFIRMED {alert['alert_id']}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
