# HTTP JSON service

This package runs a bounded echo service. It requires host-granted network
authority, accepts only JSON `POST` bodies up to 256 bytes, admits at most 16
handlers, times work out after 150 ms and drains for 300 ms on `SIGTERM`.

```sh
axiom build -o "$out/http-json-service" ./lang-examples/http-json-service
AXIOM_CAPABILITIES=network "$out/http-json-service" 127.0.0.1:8080
```

From another terminal, post a value with
`curl -X POST --data '{"value":42}' http://127.0.0.1:8080/`. Stop the service
with `SIGTERM`; it prints peak RSS metrics followed by the entry result.
Without `AXIOM_CAPABILITIES=network`, it returns `3` without opening a socket.
