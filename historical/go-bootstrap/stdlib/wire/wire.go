package wire

import (
	"bytes"
	"encoding/binary"
	"encoding/gob"
)

const (
	FormatProtobuf = iota + 1
	FormatMessagePack
	FormatGob
)

const (
	StatusOK = iota
	StatusEOF
	StatusMalformed
	StatusTruncated
	StatusLimit
	StatusUnsupported
)

type Record struct {
	ID     int32
	Name   string
	Active bool
}

type DecodeResult struct {
	Record Record
	Status int
}

type Limits struct {
	MaxFrames      int
	MaxFrameBytes  int
	MaxTotalBytes  int
	MaxStringBytes int
	MaxNesting     int
}

type StreamResult struct {
	Records  []Record
	Status   int
	Consumed int
}

func Encode(format int, record Record) ([]byte, bool) {
	switch format {
	case FormatProtobuf:
		return encodeProtobuf(record), true
	case FormatMessagePack:
		return encodeMessagePack(record), true
	case FormatGob:
		var output bytes.Buffer
		if err := gob.NewEncoder(&output).Encode(record); err != nil {
			return nil, false
		}
		return output.Bytes(), true
	default:
		return nil, false
	}
}

func Decode(format int, data []byte, maxStringBytes, maxNesting int) DecodeResult {
	if maxStringBytes < 0 || maxNesting < 0 {
		return DecodeResult{Status: StatusLimit}
	}
	var record Record
	var status int
	switch format {
	case FormatProtobuf:
		record, status = decodeProtobuf(data, maxStringBytes)
	case FormatMessagePack:
		record, status = decodeMessagePack(data, maxStringBytes, maxNesting)
	case FormatGob:
		input := bytes.NewReader(data)
		decoder := gob.NewDecoder(input)
		if err := decoder.Decode(&record); err != nil {
			status = StatusMalformed
		} else if input.Len() != 0 {
			status = StatusMalformed
		} else if len(record.Name) > maxStringBytes {
			status = StatusLimit
		} else {
			status = StatusOK
		}
	default:
		status = StatusUnsupported
	}
	if status != StatusOK {
		return DecodeResult{Status: status}
	}
	return DecodeResult{Record: record, Status: StatusOK}
}

func EncodeStream(format int, records []Record, maxFrameBytes, maxTotalBytes int) ([]byte, bool) {
	if maxFrameBytes < 0 || maxTotalBytes < 0 {
		return nil, false
	}
	var output []byte
	for _, record := range records {
		frame, ok := Encode(format, record)
		if !ok || len(frame) > maxFrameBytes || len(output)+4+len(frame) > maxTotalBytes {
			return nil, false
		}
		header := [4]byte{}
		binary.BigEndian.PutUint32(header[:], uint32(len(frame)))
		output = append(output, header[:]...)
		output = append(output, frame...)
	}
	return output, true
}

func DecodeStream(format int, data []byte, limits Limits) StreamResult {
	if limits.MaxFrames < 0 || limits.MaxFrameBytes < 0 || limits.MaxTotalBytes < 0 ||
		limits.MaxStringBytes < 0 || limits.MaxNesting < 0 || len(data) > limits.MaxTotalBytes {
		return StreamResult{Status: StatusLimit}
	}
	result := StreamResult{Records: []Record{}}
	for result.Consumed < len(data) {
		if len(result.Records) >= limits.MaxFrames {
			result.Status = StatusLimit
			return result
		}
		if len(data)-result.Consumed < 4 {
			result.Status = StatusTruncated
			return result
		}
		length := int(binary.BigEndian.Uint32(data[result.Consumed : result.Consumed+4]))
		if length > limits.MaxFrameBytes {
			result.Status = StatusLimit
			return result
		}
		if len(data)-result.Consumed-4 < length {
			result.Status = StatusTruncated
			return result
		}
		frameStart := result.Consumed + 4
		decoded := Decode(format, data[frameStart:frameStart+length], limits.MaxStringBytes, limits.MaxNesting)
		if decoded.Status != StatusOK {
			result.Status = decoded.Status
			return result
		}
		result.Records = append(result.Records, decoded.Record)
		result.Consumed = frameStart + length
	}
	result.Status = StatusEOF
	return result
}

func encodeProtobuf(record Record) []byte {
	output := appendVarint(nil, 1<<3)
	output = appendVarint(output, uint64(uint32(record.ID)))
	output = appendVarint(output, 2<<3|2)
	output = appendVarint(output, uint64(len(record.Name)))
	output = append(output, record.Name...)
	output = appendVarint(output, 3<<3)
	if record.Active {
		output = appendVarint(output, 1)
	} else {
		output = appendVarint(output, 0)
	}
	return output
}

func decodeProtobuf(data []byte, maxString int) (Record, int) {
	var record Record
	for cursor := 0; cursor < len(data); {
		key, next, ok := readVarint(data, cursor)
		if !ok || key == 0 {
			return Record{}, StatusMalformed
		}
		cursor = next
		field, kind := key>>3, key&7
		switch field {
		case 1:
			value, end, ok := readVarint(data, cursor)
			if !ok || kind != 0 {
				return Record{}, StatusMalformed
			}
			record.ID, cursor = int32(uint32(value)), end
		case 2:
			value, end, status := readBytes(data, cursor, maxString)
			if status != StatusOK || kind != 2 {
				return Record{}, max(status, StatusMalformed)
			}
			record.Name, cursor = string(value), end
		case 3:
			value, end, ok := readVarint(data, cursor)
			if !ok || kind != 0 || value > 1 {
				return Record{}, StatusMalformed
			}
			record.Active, cursor = value == 1, end
		default:
			end, ok := skipProtobuf(data, cursor, kind)
			if !ok {
				return Record{}, StatusMalformed
			}
			cursor = end
		}
	}
	return record, StatusOK
}

func appendVarint(output []byte, value uint64) []byte {
	for value >= 0x80 {
		output = append(output, byte(value)|0x80)
		value >>= 7
	}
	return append(output, byte(value))
}

func readVarint(data []byte, cursor int) (uint64, int, bool) {
	var value uint64
	for shift := uint(0); shift < 64 && cursor < len(data); shift += 7 {
		current := data[cursor]
		cursor++
		value |= uint64(current&0x7f) << shift
		if current < 0x80 {
			return value, cursor, true
		}
	}
	return 0, cursor, false
}

func readBytes(data []byte, cursor, limit int) ([]byte, int, int) {
	length, start, ok := readVarint(data, cursor)
	if !ok || length > uint64(len(data)-start) {
		return nil, cursor, StatusMalformed
	}
	if length > uint64(limit) {
		return nil, cursor, StatusLimit
	}
	return data[start : start+int(length)], start + int(length), StatusOK
}

func skipProtobuf(data []byte, cursor int, kind uint64) (int, bool) {
	switch kind {
	case 0:
		_, end, ok := readVarint(data, cursor)
		return end, ok
	case 1:
		return cursor + 8, cursor+8 <= len(data)
	case 2:
		length, start, ok := readVarint(data, cursor)
		return start + int(length), ok && length <= uint64(len(data)-start)
	case 5:
		return cursor + 4, cursor+4 <= len(data)
	default:
		return cursor, false
	}
}

func encodeMessagePack(record Record) []byte {
	output := []byte{0x83}
	output = appendString(output, "id")
	output = append(output, 0xd2, byte(record.ID>>24), byte(record.ID>>16), byte(record.ID>>8), byte(record.ID))
	output = appendString(output, "name")
	output = appendString(output, record.Name)
	output = appendString(output, "active")
	if record.Active {
		output = append(output, 0xc3)
	} else {
		output = append(output, 0xc2)
	}
	return output
}

func appendString(output []byte, value string) []byte {
	length := len(value)
	switch {
	case length < 32:
		output = append(output, 0xa0|byte(length))
	case length <= 0xff:
		output = append(output, 0xd9, byte(length))
	case length <= 0xffff:
		output = append(output, 0xda, byte(length>>8), byte(length))
	default:
		output = append(output, 0xdb, byte(length>>24), byte(length>>16), byte(length>>8), byte(length))
	}
	return append(output, value...)
}

func decodeMessagePack(data []byte, maxString, maxNesting int) (Record, int) {
	cursor := 0
	count, ok := mapLength(data, &cursor)
	if maxNesting < 1 {
		return Record{}, StatusLimit
	}
	if !ok {
		return Record{}, StatusMalformed
	}
	var record Record
	for range count {
		key, status := stringValue(data, &cursor, maxString)
		if status != StatusOK {
			return Record{}, status
		}
		switch key {
		case "id":
			value, ok := integerValue(data, &cursor)
			if !ok || value < -1<<31 || value > 1<<31-1 {
				return Record{}, StatusMalformed
			}
			record.ID = int32(value)
		case "name":
			value, status := stringValue(data, &cursor, maxString)
			if status != StatusOK {
				return Record{}, status
			}
			record.Name = value
		case "active":
			if cursor >= len(data) || (data[cursor] != 0xc2 && data[cursor] != 0xc3) {
				return Record{}, StatusMalformed
			}
			record.Active = data[cursor] == 0xc3
			cursor++
		default:
			if status := skipMessagePack(data, &cursor, maxNesting-1, maxString); status != StatusOK {
				return Record{}, status
			}
		}
	}
	if cursor != len(data) {
		return Record{}, StatusMalformed
	}
	return record, StatusOK
}

func mapLength(data []byte, cursor *int) (int, bool) {
	if *cursor >= len(data) {
		return 0, false
	}
	tag := data[*cursor]
	*cursor++
	if tag&0xf0 == 0x80 {
		return int(tag & 0x0f), true
	}
	if tag == 0xde && *cursor+2 <= len(data) {
		value := int(binary.BigEndian.Uint16(data[*cursor : *cursor+2]))
		*cursor += 2
		return value, true
	}
	return 0, false
}

func stringValue(data []byte, cursor *int, limit int) (string, int) {
	length, ok := stringLength(data, cursor)
	if !ok || length > len(data)-*cursor {
		return "", StatusMalformed
	}
	if length > limit {
		return "", StatusLimit
	}
	value := string(data[*cursor : *cursor+length])
	*cursor += length
	return value, StatusOK
}

func stringLength(data []byte, cursor *int) (int, bool) {
	if *cursor >= len(data) {
		return 0, false
	}
	tag := data[*cursor]
	*cursor++
	if tag&0xe0 == 0xa0 {
		return int(tag & 0x1f), true
	}
	width := 0
	switch tag {
	case 0xd9:
		width = 1
	case 0xda:
		width = 2
	case 0xdb:
		width = 4
	default:
		return 0, false
	}
	if *cursor+width > len(data) {
		return 0, false
	}
	var length uint32
	for range width {
		length = length<<8 | uint32(data[*cursor])
		*cursor++
	}
	if uint64(length) > uint64(len(data)) {
		return 0, false
	}
	return int(length), true
}

func integerValue(data []byte, cursor *int) (int64, bool) {
	if *cursor >= len(data) {
		return 0, false
	}
	tag := data[*cursor]
	*cursor++
	switch {
	case tag <= 0x7f:
		return int64(tag), true
	case tag >= 0xe0:
		return int64(int8(tag)), true
	case tag == 0xd2 && *cursor+4 <= len(data):
		value := int32(binary.BigEndian.Uint32(data[*cursor : *cursor+4]))
		*cursor += 4
		return int64(value), true
	default:
		return 0, false
	}
}

func skipMessagePack(data []byte, cursor *int, nesting, maxString int) int {
	if *cursor >= len(data) {
		return StatusMalformed
	}
	if nesting < 0 {
		return StatusLimit
	}
	tag := data[*cursor]
	if tag <= 0x7f || tag >= 0xe0 || tag == 0xc0 || tag == 0xc2 || tag == 0xc3 {
		*cursor++
		return StatusOK
	}
	if tag&0xe0 == 0xa0 || tag == 0xd9 || tag == 0xda || tag == 0xdb {
		_, status := stringValue(data, cursor, maxString)
		return status
	}
	if tag == 0xd2 {
		if *cursor+5 > len(data) {
			return StatusMalformed
		}
		*cursor += 5
		return StatusOK
	}
	containerCursor := *cursor
	if count, ok := mapLength(data, &containerCursor); ok {
		if nesting == 0 {
			return StatusLimit
		}
		*cursor = containerCursor
		for range count * 2 {
			if status := skipMessagePack(data, cursor, nesting-1, maxString); status != StatusOK {
				return status
			}
		}
		return StatusOK
	}
	containerCursor = *cursor
	if count, ok := arrayLength(data, &containerCursor); ok {
		if nesting == 0 {
			return StatusLimit
		}
		*cursor = containerCursor
		for range count {
			if status := skipMessagePack(data, cursor, nesting-1, maxString); status != StatusOK {
				return status
			}
		}
		return StatusOK
	}
	return StatusMalformed
}

func arrayLength(data []byte, cursor *int) (int, bool) {
	if *cursor >= len(data) {
		return 0, false
	}
	tag := data[*cursor]
	*cursor++
	if tag&0xf0 == 0x90 {
		return int(tag & 0x0f), true
	}
	if tag == 0xdc && *cursor+2 <= len(data) {
		value := int(binary.BigEndian.Uint16(data[*cursor : *cursor+2]))
		*cursor += 2
		return value, true
	}
	return 0, false
}
