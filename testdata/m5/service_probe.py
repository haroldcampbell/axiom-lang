import concurrent.futures
import http.client
import json
import sys


def request(port, body):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    connection.request("POST", "/", body=body, headers={"Content-Type": "application/json"})
    response = connection.getresponse()
    payload = response.read()
    connection.close()
    return response.status, payload.decode("utf-8")


def main():
    port = int(sys.argv[1])
    assert request(port, '{"value":42}') == (200, '{"value":42}')
    status, payload = request(port, "not-json")
    assert status == 400 and "malformed_json" in payload
    status, payload = request(port, '"' + "x" * 300 + '"')
    assert status == 413 and "request_too_large" in payload
    status, payload = request(port, '"slow"')
    assert status == 504 and "deadline" in payload
    with concurrent.futures.ThreadPoolExecutor(max_workers=24) as pool:
        statuses = list(pool.map(lambda _: request(port, '"slow"')[0], range(24)))
    assert set(statuses) <= {503, 504}
    assert 503 in statuses and 504 in statuses
    print(json.dumps({"normal": 200, "malformed": 400, "oversized": 413, "deadline": 504, "saturation": statuses.count(503)}, sort_keys=True))


if __name__ == "__main__":
    main()
