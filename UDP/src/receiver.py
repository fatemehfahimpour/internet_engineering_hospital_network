import json
import socket

HOST = "127.0.0.1"
PORT = 6000
HOSPITAL = "hospital-a"
REQUIRED_FIELDS = ("alert_id", "incident_id", "priority", "instruction")


def main():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind((HOST, PORT))
        print(f"{HOSPITAL} listening on {HOST}:{PORT}", flush=True)
        while True:
            data, sender = sock.recvfrom(65535)
            try:
                alert = json.loads(data.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                continue

            if (
                not isinstance(alert, dict)
                or alert.get("type") != "ALERT"
                or alert.get("destination") != HOSPITAL
                or not all(
                    isinstance(alert.get(field), str) and alert[field].strip()
                    for field in REQUIRED_FIELDS
                )
            ):
                continue

            print(f"PROCESSED {alert['alert_id']}: {alert['instruction']}", flush=True)
            ack = {"type": "ACK", "alert_id": alert["alert_id"], "receiver": HOSPITAL}
            sock.sendto(json.dumps(ack).encode("utf-8"), sender)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
