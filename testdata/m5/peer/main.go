package main

import (
	"bytes"
	"encoding/binary"
	"encoding/gob"
	"fmt"
	"os"
)

type Record struct {
	ID     int32
	Name   string
	Active bool
}

var expected = Record{ID: 42, Name: "Axiom λ", Active: true}

func main() {
	if len(os.Args) != 4 || (os.Args[1] != "encode" && os.Args[1] != "decode") {
		fmt.Fprintln(os.Stderr, "usage: peer encode|decode protobuf|messagepack|gob FILE")
		os.Exit(2)
	}
	if os.Args[1] == "encode" {
		data, err := encode(os.Args[2], expected)
		if err == nil {
			err = os.WriteFile(os.Args[3], data, 0o600)
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	data, err := os.ReadFile(os.Args[3])
	if err == nil {
		var got Record
		got, err = decode(os.Args[2], data)
		if err == nil && got != expected {
			err = fmt.Errorf("value mismatch: %#v", got)
		}
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func encode(format string, record Record) ([]byte, error) {
	switch format {
	case "protobuf":
		output := []byte{0x08, byte(record.ID), 0x12, byte(len(record.Name))}
		output = append(output, record.Name...)
		return append(output, 0x18, 0x01), nil
	case "messagepack":
		output := []byte{0x83, 0xa2, 'i', 'd', 0xd2, 0, 0, 0, byte(record.ID), 0xa4, 'n', 'a', 'm', 'e', byte(0xa0 | len(record.Name))}
		output = append(output, record.Name...)
		return append(output, 0xa6, 'a', 'c', 't', 'i', 'v', 'e', 0xc3), nil
	case "gob":
		var output bytes.Buffer
		err := gob.NewEncoder(&output).Encode(record)
		return output.Bytes(), err
	default:
		return nil, fmt.Errorf("unsupported format %q", format)
	}
}

func decode(format string, data []byte) (Record, error) {
	switch format {
	case "protobuf":
		if len(data) < 7 || data[0] != 0x08 || data[2] != 0x12 {
			return Record{}, fmt.Errorf("invalid protobuf")
		}
		length := int(data[3])
		if 6+length != len(data) || data[4+length] != 0x18 || data[5+length] != 1 {
			return Record{}, fmt.Errorf("invalid protobuf framing")
		}
		return Record{ID: int32(data[1]), Name: string(data[4 : 4+length]), Active: true}, nil
	case "messagepack":
		if len(data) < 19 || data[0] != 0x83 || data[1] != 0xa2 || string(data[2:4]) != "id" || data[4] != 0xd2 {
			return Record{}, fmt.Errorf("invalid messagepack")
		}
		id := int32(binary.BigEndian.Uint32(data[5:9]))
		if data[9] != 0xa4 || string(data[10:14]) != "name" {
			return Record{}, fmt.Errorf("invalid messagepack name")
		}
		length := int(data[14] & 0x1f)
		end := 15 + length
		if end+8 != len(data) || data[end] != 0xa6 || string(data[end+1:end+7]) != "active" || data[end+7] != 0xc3 {
			return Record{}, fmt.Errorf("invalid messagepack tail")
		}
		return Record{ID: id, Name: string(data[15:end]), Active: true}, nil
	case "gob":
		var record Record
		err := gob.NewDecoder(bytes.NewReader(data)).Decode(&record)
		return record, err
	default:
		return Record{}, fmt.Errorf("unsupported format %q", format)
	}
}
