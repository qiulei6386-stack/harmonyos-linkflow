package dnswire

import "bytes"

const optSize = 11 // of an OPT record without options

// Fit returns the reply to query as the asker can take it in one datagram: 512 bytes, or what the query offers (EDNS), and
// never more than limit. If the reply is longer, only as many whole answers as fit are left of it, and it says that there
// are more (TC): the asker asks again over TCP.
func Fit(query, reply []byte, limit int) []byte {
	offered := offeredSize(query)
	limit = min(limit, max(offered, 512))
	if len(reply) <= limit || len(reply) < headerSize {
		return reply
	}
	_, end, ok := readQuestion(reply)
	if !ok {
		return reply
	}
	if offered > 0 {
		limit -= optSize
	}
	answers := 0
	for range be.Uint16(reply[6:]) {
		next := skipName(reply, end)
		if next < 0 || next+10 > len(reply) {
			break
		}
		if next += 10 + int(be.Uint16(reply[next+8:])); next > min(limit, len(reply)) {
			break
		}
		end = next
		answers++
	}
	short := bytes.Clone(reply[:end])
	be.PutUint16(short[2:], be.Uint16(short[2:])|tc)
	be.PutUint16(short[6:], uint16(answers))
	be.PutUint32(short[8:], 0)
	if offered > 0 {
		short[11] = 1
		short = append(short, 0, 0, 41, 0x04, 0xd0, 0, 0, 0, 0, 0, 0) // 1232 bytes
	}
	return short
}

// offeredSize is what a query with an OPT record says its asker can take, or 0.
func offeredSize(query []byte) int {
	if len(query) < headerSize {
		return 0
	}
	_, end, ok := readQuestion(query)
	if !ok || be.Uint16(query[10:]) == 0 || len(query)-end < optSize || query[end] != 0 || be.Uint16(query[end+1:]) != 41 {
		return 0
	}
	return int(be.Uint16(query[end+3:]))
}
