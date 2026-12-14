# Wire interchange

This example round-trips `wire.Record { ID, Name, Active }` through Protocol
Buffers, MessagePack and Go gob. It checks value equality. Canonical Axiom
encoding is the only byte-equality promise; the release tests also exchange
each encoding with an independently compiled peer.

```sh
axiom build -o "$out/wire-interchange" ./lang-examples/wire-interchange/main.ax
axiom run "$out/wire-interchange"
```

The native wrapper prints `0` when all three values round-trip.

The format selectors are the public integer constants
`wire.FormatProtobuf`, `wire.FormatMessagePack`, and `wire.FormatGob`. They are
used by the [`std.wire` implementation](../../bootstrap/stdlib/wire/module.ax).
They predate Axiom's enum feature and remain integers for compatibility; a
typed migration needs to preserve the existing wire values and package API.
