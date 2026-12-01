# HTTP JSON service

This package runs a bounded echo service. It requires host-granted network
authority, accepts only JSON `POST` bodies up to 256 bytes, admits at most 16
handlers, times work out after 150 ms and drains for 300 ms on `SIGTERM`.

```sh
axiom build -o "$out/http-json-service" ./lang-examples/http-json-service
```

The portable M6 offline gate verifies compilation and denied authority without
opening a listener. Network execution remains a host-ABI verification workload
outside that offline gate.

In a network-enabled host harness, post a value from another terminal with
`curl -X POST --data '{"value":42}' http://127.0.0.1:8080/`. Stop the service
with `SIGTERM`; it prints peak RSS metrics followed by the entry result.
Without `AXIOM_CAPABILITIES=network`, it returns `3` without opening a socket.
