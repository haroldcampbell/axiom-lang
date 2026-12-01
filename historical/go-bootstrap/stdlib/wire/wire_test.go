package wire

import (
	"bytes"
	"encoding/binary"
	"testing"
)

func TestCodecRoundTrips(t *testing.T) {
	want := Record{ID: 42, Name: "Axiom λ", Active: true}
	for _, format := range []int{FormatProtobuf, FormatMessagePack, FormatGob} {
		encoded, ok := Encode(format, want)
		if !ok {
			t.Fatalf("format %d did not encode", format)
		}
		got := Decode(format, encoded, 64, 8)
		if got.Status != StatusOK || got.Record != want {
			t.Fatalf("format %d: %#v", format, got)
		}
	}
}

func TestUnknownFieldsAndKeys(t *testing.T) {
	record := Record{ID: 7, Name: "peer", Active: true}
	protobuf, _ := Encode(FormatProtobuf, record)
	protobuf = appendVarint(protobuf, 9<<3)
	protobuf = appendVarint(protobuf, 99)
	if got := Decode(FormatProtobuf, protobuf, 32, 4); got.Status != StatusOK || got.Record != record {
		t.Fatalf("protobuf unknown field: %#v", got)
	}
	messagePack, _ := Encode(FormatMessagePack, record)
	messagePack[0] = 0x84
	messagePack = append(messagePack, 0xa5, 'e', 'x', 't', 'r', 'a', 0x91, 0x01)
	if got := Decode(FormatMessagePack, messagePack, 32, 4); got.Status != StatusOK || got.Record != record {
		t.Fatalf("messagepack unknown key: %#v", got)
	}
}

func TestStreamTerminalStatusesAndAtomicFrames(t *testing.T) {
	limits := Limits{MaxFrames: 3, MaxFrameBytes: 1024, MaxTotalBytes: 4096, MaxStringBytes: 64, MaxNesting: 4}
	stream, ok := EncodeStream(FormatProtobuf, []Record{{ID: 1}, {ID: 2}}, 1024, 4096)
	if !ok {
		t.Fatal("stream encode failed")
	}
	if got := DecodeStream(FormatProtobuf, stream, limits); got.Status != StatusEOF || len(got.Records) != 2 {
		t.Fatalf("clean stream: %#v", got)
	}
	if got := DecodeStream(FormatProtobuf, stream[:len(stream)-1], limits); got.Status != StatusTruncated || len(got.Records) != 1 {
		t.Fatalf("truncated stream: %#v", got)
	}
	bad := append([]byte(nil), stream...)
	second := 4 + int(binary.BigEndian.Uint32(bad[:4]))
	bad[second+4] = 0
	if got := DecodeStream(FormatProtobuf, bad, limits); got.Status != StatusMalformed || len(got.Records) != 1 {
		t.Fatalf("malformed second frame leaked a record: %#v", got)
	}
	limited := limits
	limited.MaxFrames = 1
	if got := DecodeStream(FormatProtobuf, stream, limited); got.Status != StatusLimit || !bytes.Equal(stream[:got.Consumed], stream[:second]) {
		t.Fatalf("frame limit: %#v", got)
	}
}

func TestStringAndNestingLimitsApplyToAllFormats(t *testing.T) {
	record := Record{ID: 1, Name: "too long", Active: true}
	for _, format := range []int{FormatProtobuf, FormatMessagePack, FormatGob} {
		encoded, _ := Encode(format, record)
		if got := Decode(format, encoded, 3, 4); got.Status != StatusLimit {
			t.Fatalf("format %d string limit: %#v", format, got)
		}
	}
	record = Record{ID: 1, Name: "ok", Active: true}
	encoded, _ := Encode(FormatMessagePack, record)
	encoded[0] = 0x84
	encoded = append(encoded, 0xa5, 'e', 'x', 't', 'r', 'a', 0x91, 0x91, 0x01)
	if got := Decode(FormatMessagePack, encoded, 32, 1); got.Status != StatusLimit {
		t.Fatalf("nesting limit: %#v", got)
	}
}
