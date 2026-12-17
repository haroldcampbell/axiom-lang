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

The format selectors are the variants of the `wire.Format` enum:
`wire.Format.Protobuf`, `wire.Format.MessagePack`, and `wire.Format.Gob`,
declared in the [`std.wire` implementation](../../bootstrap/stdlib/wire/module.ax).
Their `i32` backing values (1, 2 and 3) are the integers the constants
`wire.FormatProtobuf`, `wire.FormatMessagePack` and `wire.FormatGob` had
before M55.
