# Wire interchange

This example round-trips the fixed M5 record through Protocol Buffers,
MessagePack and Go gob. It checks value equality; canonical Axiom encoding is
the only byte-equality promise. The M5 verifier also exchanges each encoding
with an independently compiled peer.

```sh
axiom build -o "$out/wire-interchange" ./lang-examples/wire-interchange/main.ax
axiom run "$out/wire-interchange"
```

The native wrapper prints `0` when all three values round-trip.
