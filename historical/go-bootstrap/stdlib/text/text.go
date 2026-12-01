package text

import "unicode/utf8"

func ValidUTF8(value string) bool { return utf8.ValidString(value) }
func ByteLen(value string) int    { return len(value) }
