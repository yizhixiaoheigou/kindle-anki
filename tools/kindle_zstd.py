#!/usr/bin/env python3
"""Zstandard decompression in plain Python, written from RFC 8878.

Anki's default ``.apkg`` export compresses the collection, the media list and
every media file with zstd, and Python has no zstd module before 3.14. The
browser converter has the same decoder in web/apkg.js.

Dictionaries are not supported (Anki uses none), and an optional content
checksum is skipped: the zip entry around the data already has a CRC.
"""

from __future__ import annotations


class ZstdError(ValueError):
    """Raised when data is not a zstd stream this decoder can read."""


_MAGIC = 0xFD2FB528
_SKIPPABLE_MAGIC = 0x184D2A50
_MAX_BLOCK = 128 * 1024
# Zero bytes put before a backward bit stream, so that a table look-up near its
# start needs no special case.
_PAD = 16

_LITERAL_LENGTHS = tuple((value, 0) for value in range(16)) + (
    (16, 1), (18, 1), (20, 1), (22, 1), (24, 2), (28, 2), (32, 3), (40, 3), (48, 4),
    (64, 6), (128, 7), (256, 8), (512, 9), (1024, 10), (2048, 11), (4096, 12),
    (8192, 13), (16384, 14), (32768, 15), (65536, 16),
)
_MATCH_LENGTHS = tuple((value, 0) for value in range(3, 35)) + (
    (35, 1), (37, 1), (39, 1), (41, 1), (43, 2), (47, 2), (51, 3), (59, 3), (67, 4),
    (83, 4), (99, 5), (131, 7), (259, 8), (515, 9), (1027, 10), (2051, 11), (4099, 12),
    (8195, 13), (16387, 14), (32771, 15), (65539, 16),
)


def _fse_table(counts: list[int], accuracy: int) -> list[tuple[int, int, int]]:
    """State -> (symbol, bits to read, base of the next state)."""

    size = 1 << accuracy
    symbols = [0] * size
    upcoming = [0] * len(counts)
    high = size
    for symbol, count in enumerate(counts):
        if count == -1:
            high -= 1
            symbols[high] = symbol
            upcoming[symbol] = 1
        else:
            upcoming[symbol] = count
    step = (size >> 1) + (size >> 3) + 3
    position = 0
    for symbol, count in enumerate(counts):
        for _ in range(count):
            symbols[position] = symbol
            position = (position + step) & (size - 1)
            while position >= high:
                position = (position + step) & (size - 1)
    if position != 0:
        raise ZstdError("damaged zstd table")
    table = []
    for symbol in symbols:
        number = upcoming[symbol]
        upcoming[symbol] += 1
        bits = accuracy - number.bit_length() + 1
        table.append((symbol, bits, (number << bits) - size))
    return table


def _read_fse_table(
    data: bytes, start: int, end: int, max_accuracy: int, max_symbol: int
) -> tuple[list[tuple[int, int, int]], int, int]:
    """Read a table description; return (table, accuracy, next offset)."""

    # A description is far shorter than this, and zeros past the end only
    # lead to the length check below.
    stream = int.from_bytes(data[start:min(end, start + 512)], "little")
    accuracy = (stream & 15) + 5
    if accuracy > max_accuracy:
        raise ZstdError("damaged zstd table")
    position = 4
    remaining = 1 << accuracy
    counts: list[int] = []
    while remaining > 0:
        if len(counts) > max_symbol:
            raise ZstdError("damaged zstd table")
        # The value is 0..remaining+1; the smallest ones take one bit less.
        bits = (remaining + 1).bit_length()
        value = (stream >> position) & ((1 << bits) - 1)
        low = value & ((1 << (bits - 1)) - 1)
        spare = (1 << bits) - 2 - remaining
        if low < spare:
            value = low
            position += bits - 1
        else:
            if value != low:
                value -= spare
            position += bits
        count = value - 1
        counts.append(count)
        remaining -= abs(count)
        if count == 0:
            while True:
                repeat = (stream >> position) & 3
                position += 2
                counts.extend([0] * repeat)
                if repeat != 3:
                    break
    offset = start + (position + 7) // 8
    if remaining < 0 or len(counts) > max_symbol + 1 or offset > end:
        raise ZstdError("damaged zstd table")
    return _fse_table(counts, accuracy), accuracy, offset


_PREDEFINED = {
    "literals": (_fse_table(
        [4, 3] + [2] * 11 + [1] * 3 + [2] * 9 + [3, 2] + [1] * 5 + [-1] * 4, 6), 6),
    "offsets": (_fse_table([1] * 6 + [2] * 3 + [1] * 15 + [-1] * 5, 5), 5),
    "matches": (_fse_table([1, 4, 3] + [2] * 6 + [1] * 37 + [-1] * 7, 6), 6),
}


def _open_backward(data: bytes) -> tuple[bytes, int]:
    """Pad a backward bit stream; return it and the position of its first bit."""

    if not data or not data[-1]:
        raise ZstdError("damaged zstd bit stream")
    padded = bytes(_PAD) + data
    return padded, len(padded) * 8 - 9 + data[-1].bit_length()


def _huffman_weights(data: bytes) -> list[int]:
    """Weights written as an FSE stream read by two alternating states."""

    table, accuracy, offset = _read_fse_table(data, 0, len(data), 6, 255)
    padded, position = _open_backward(data[offset:])
    stream = int.from_bytes(padded, "little")
    floor = _PAD * 8
    states = []
    for _ in range(2):
        position -= accuracy
        states.append((stream >> position) & ((1 << accuracy) - 1))
    if position < floor:
        raise ZstdError("damaged zstd weights")
    weights: list[int] = []
    turn = 0
    while True:
        symbol, bits, base = table[states[turn]]
        weights.append(symbol)
        if len(weights) > 254:
            raise ZstdError("damaged zstd weights")
        if position - bits < floor:
            weights.append(table[states[1 - turn]][0])
            return weights
        position -= bits
        states[turn] = base + ((stream >> position) & ((1 << bits) - 1))
        turn = 1 - turn


def _read_huffman_table(data: bytes, start: int, end: int) -> tuple[tuple[list[int], list[int], int], int]:
    """Return ((symbols, lengths, width), next offset)."""

    if start >= end:
        raise ZstdError("damaged zstd literals")
    header = data[start]
    offset = start + 1
    if header < 128:
        stop = offset + header
        if stop > end:
            raise ZstdError("damaged zstd literals")
        weights = _huffman_weights(data[offset:stop])
    else:
        count = header - 127
        stop = offset + (count + 1) // 2
        if stop > end:
            raise ZstdError("damaged zstd literals")
        weights = []
        for value in data[offset:stop]:
            weights += (value >> 4, value & 15)
        del weights[count:]
    total = sum(1 << (weight - 1) for weight in weights if weight)
    width = total.bit_length()
    # The last weight is not written: it fills the table up to a power of two.
    missing = (1 << width) - total
    if not total or width > 11 or missing & (missing - 1):
        raise ZstdError("damaged zstd weights")
    weights.append(missing.bit_length())
    symbols: list[int] = []
    lengths: list[int] = []
    for weight in range(1, width + 1):
        for symbol, value in enumerate(weights):
            if value == weight:
                symbols += [symbol] * (1 << (weight - 1))
                lengths += [width + 1 - weight] * (1 << (weight - 1))
    if len(symbols) != 1 << width:
        raise ZstdError("damaged zstd weights")
    return (symbols, lengths, width), stop


def _huffman_stream(table: tuple[list[int], list[int], int], data: bytes, count: int) -> bytearray:
    symbols, lengths, width = table
    mask = (1 << width) - 1
    padded, position = _open_backward(data)
    out = bytearray()
    append = out.append
    while count:
        # Work on a small window: shifting the whole stream would be slow.
        low = max(0, (position >> 3) - 48)
        window = int.from_bytes(padded[low:(position + 7) >> 3], "little")
        shift = position - low * 8 - width
        batch = min(count, shift // width + 1)
        if batch <= 0:
            raise ZstdError("damaged zstd literals")
        for _ in range(batch):
            index = (window >> shift) & mask
            append(symbols[index])
            shift -= lengths[index]
        position = shift + width + low * 8
        count -= batch
    if position != _PAD * 8:
        raise ZstdError("damaged zstd literals")
    return out


class _Frame:
    """What one block hands to the next inside a frame."""

    def __init__(self) -> None:
        self.huffman: tuple[list[int], list[int], int] | None = None
        self.tables: dict[str, tuple[list[tuple[int, int, int]], int]] = {}
        self.repeats = [1, 4, 8]

    def literals(self, data: bytes, start: int, end: int) -> tuple[bytes | bytearray, int]:
        kind = data[start] & 3
        size_format = (data[start] >> 2) & 3
        if kind < 2:  # raw, or one byte repeated
            header = {1: 2, 3: 3}.get(size_format, 1)
            value = int.from_bytes(data[start:start + header], "little")
            size = value >> (3 if header == 1 else 4)
            offset = start + header
            stop = offset + (size if kind == 0 else 1)
            if stop > end or size > _MAX_BLOCK:
                raise ZstdError("damaged zstd literals")
            return (data[offset:stop] if kind == 0 else data[offset:stop] * size), stop
        header = max(3, size_format + 2)
        bits = (10, 10, 14, 18)[size_format]
        value = int.from_bytes(data[start:start + header], "little") >> 4
        size = value & ((1 << bits) - 1)
        offset = start + header
        stop = offset + (value >> bits)
        if stop > end or size > _MAX_BLOCK:
            raise ZstdError("damaged zstd literals")
        if kind == 2:
            self.huffman, offset = _read_huffman_table(data, offset, stop)
        if self.huffman is None:
            raise ZstdError("damaged zstd literals")
        if size_format == 0:
            return _huffman_stream(self.huffman, data[offset:stop], size), stop
        share = (size + 3) // 4
        cursor = offset + 6
        out = bytearray()
        for index in range(4):
            if index < 3:
                length = int.from_bytes(data[offset + index * 2:offset + index * 2 + 2], "little")
                following, count = cursor + length, share
            else:
                following, count = stop, size - share * 3
            if following > stop or count < 0:
                raise ZstdError("damaged zstd literals")
            out += _huffman_stream(self.huffman, data[cursor:following], count)
            cursor = following
        return out, stop

    def _table(
        self, name: str, mode: int, data: bytes, start: int, end: int, max_accuracy: int, max_symbol: int
    ) -> int:
        if mode == 0:
            self.tables[name] = _PREDEFINED[name]
        elif mode == 1:
            if start >= end or data[start] > max_symbol:
                raise ZstdError("damaged zstd sequences")
            self.tables[name] = ([(data[start], 0, 0)], 0)
            start += 1
        elif mode == 2:
            table, accuracy, start = _read_fse_table(data, start, end, max_accuracy, max_symbol)
            self.tables[name] = (table, accuracy)
        elif name not in self.tables:
            raise ZstdError("damaged zstd sequences")
        return start

    def block(self, data: bytes, start: int, end: int, out: bytearray, frame_start: int) -> None:
        if start >= end:
            raise ZstdError("damaged zstd block")
        literals, offset = self.literals(data, start, end)
        if offset >= end:
            raise ZstdError("damaged zstd block")
        count = data[offset]
        offset += 1
        if count >= 128:
            if count < 255:
                count = ((count - 128) << 8) + int.from_bytes(data[offset:offset + 1], "little")
                offset += 1
            else:
                count = int.from_bytes(data[offset:offset + 2], "little") + 0x7F00
                offset += 2
        if not count:
            out += literals
            return
        if offset >= end:
            raise ZstdError("damaged zstd sequences")
        modes = data[offset]
        offset = self._table("literals", modes >> 6, data, offset + 1, end, 9, 35)
        offset = self._table("offsets", (modes >> 4) & 3, data, offset, end, 8, 31)
        offset = self._table("matches", (modes >> 2) & 3, data, offset, end, 9, 52)
        self._sequences(data[offset:end], count, literals, out, frame_start)

    def _sequences(
        self, data: bytes, count: int, literals: bytes | bytearray, out: bytearray, frame_start: int
    ) -> None:
        literal_table, literal_accuracy = self.tables["literals"]
        offset_table, offset_accuracy = self.tables["offsets"]
        match_table, match_accuracy = self.tables["matches"]
        padded, position = _open_backward(data)
        floor = _PAD * 8
        first, second, third = self.repeats
        limit = len(out) + _MAX_BLOCK

        def take(bits: int) -> int:
            nonlocal position
            position -= bits
            if position < floor:
                raise ZstdError("damaged zstd sequences")
            low = position >> 3
            return (int.from_bytes(padded[low:low + 5], "little") >> (position & 7)) & ((1 << bits) - 1)

        literal_state = take(literal_accuracy)
        offset_state = take(offset_accuracy)
        match_state = take(match_accuracy)
        used = 0
        while True:
            literal_code, literal_bits, literal_next = literal_table[literal_state]
            offset_code, offset_bits, offset_next = offset_table[offset_state]
            match_code, match_bits, match_next = match_table[match_state]
            value = (1 << offset_code) + take(offset_code)
            base, extra = _MATCH_LENGTHS[match_code]
            match_length = base + take(extra) if extra else base
            base, extra = _LITERAL_LENGTHS[literal_code]
            literal_length = base + take(extra) if extra else base

            if value > 3:
                distance = value - 3
                first, second, third = distance, first, second
            else:
                if not literal_length:
                    value += 1
                if value == 1:
                    distance = first
                elif value == 2:
                    distance = second
                    first, second = second, first
                else:
                    distance = third if value == 3 else first - 1
                    first, second, third = distance, first, second

            if literal_length:
                out += literals[used:used + literal_length]
                used += literal_length
            source = len(out) - distance
            if distance < 1 or source < frame_start or used > len(literals):
                raise ZstdError("damaged zstd sequences")
            if distance >= match_length:
                out += out[source:source + match_length]
            else:
                pattern = out[source:]
                out += (pattern * (match_length // distance + 1))[:match_length]
            if len(out) > limit:
                raise ZstdError("damaged zstd block")

            count -= 1
            if not count:
                break
            literal_state = literal_next + take(literal_bits)
            match_state = match_next + take(match_bits)
            offset_state = offset_next + take(offset_bits)
        if position != floor:
            raise ZstdError("damaged zstd sequences")
        out += literals[used:]
        if len(out) > limit:
            raise ZstdError("damaged zstd block")
        self.repeats = [first, second, third]


def decompress(data: bytes, max_size: int) -> bytes:
    """Decompress every frame in ``data``; refuse to grow past ``max_size``."""

    out = bytearray()
    offset = 0
    seen = False
    while offset < len(data):
        magic = int.from_bytes(data[offset:offset + 4], "little")
        if magic & 0xFFFFFFF0 == _SKIPPABLE_MAGIC and len(data) - offset >= 8:
            offset += 8 + int.from_bytes(data[offset + 4:offset + 8], "little")
            continue
        if magic != _MAGIC or len(data) - offset < 6:
            raise ZstdError("not zstd data")
        seen = True
        descriptor = data[offset + 4]
        offset += 5
        single_segment = descriptor & 0x20
        if descriptor & 0x08:
            raise ZstdError("unknown zstd frame")
        if not single_segment:
            offset += 1  # window size; the whole output stays in memory anyway
        dictionary = (0, 1, 2, 4)[descriptor & 3]
        if any(data[offset:offset + dictionary]):
            raise ZstdError("zstd dictionaries are not supported")
        offset += dictionary
        size_bytes = (1 if single_segment else 0, 2, 4, 8)[descriptor >> 6]
        declared = None
        if size_bytes:
            declared = int.from_bytes(data[offset:offset + size_bytes], "little")
            if size_bytes == 2:
                declared += 256
            offset += size_bytes
        frame = _Frame()
        frame_start = len(out)
        last = False
        while not last:
            if offset + 3 > len(data):
                raise ZstdError("zstd data ends too early")
            header = int.from_bytes(data[offset:offset + 3], "little")
            offset += 3
            last = bool(header & 1)
            kind = (header >> 1) & 3
            size = header >> 3
            stop = offset + (1 if kind == 1 else size)
            if stop > len(data):
                raise ZstdError("zstd data ends too early")
            if kind == 3 or size > _MAX_BLOCK:
                raise ZstdError("damaged zstd block")
            if kind == 0:
                out += data[offset:stop]
            elif kind == 1:
                out += data[offset:stop] * size
            else:
                frame.block(data, offset, stop, out, frame_start)
            offset = stop
            if len(out) > max_size:
                raise ZstdError("too large to read")
        if declared is not None and len(out) - frame_start != declared:
            raise ZstdError("damaged zstd frame")
        if descriptor & 0x04:
            offset += 4
            if offset > len(data):
                raise ZstdError("zstd data ends too early")
    if not seen:
        raise ZstdError("not zstd data")
    return bytes(out)
