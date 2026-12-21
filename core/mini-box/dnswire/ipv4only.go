package dnswire

// NoIPv6 synthesizes NOERROR/NODATA only for AAAA queries in IPv4-only mode.
func NoIPv6(query []byte) []byte {
	q, err := parseQuery(query)
	if err != nil || q.typ != 28 {
		return nil
	}
	_, end, ok := readQuestion(query)
	if !ok {
		return nil
	}
	reply := append([]byte(nil), query[:end]...)
	be.PutUint16(reply[2:], 0x8080|(be.Uint16(query[2:])&0x0110))
	be.PutUint16(reply[10:], 0)
	return reply
}
