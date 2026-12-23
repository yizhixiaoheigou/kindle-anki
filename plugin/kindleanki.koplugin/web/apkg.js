/*
 * Low-level .apkg reading helpers for the browser converter: a zip reader,
 * a zip writer, a zstd decoder, a minimal read-only SQLite parser, and image
 * size sniffing.
 *
 * No external dependencies. Zip decompression uses the standard
 * DecompressionStream; the SQLite side only decodes whole tables, with and
 * without rowids, which mirrors what the desktop Python importer reads
 * through sqlite3.
 *
 * Exposed as window.KindleApkg in the browser, module.exports under Node.
 */
(function (root, factory) {
    "use strict";
    var api = factory();
    if (typeof module !== "undefined" && module.exports) {
        module.exports = api;
    } else {
        root.KindleApkg = api;
    }
})(typeof self !== "undefined" ? self : this, function () {
    "use strict";

    var MAX_ZIP_ENTRY_BYTES = 512 * 1024 * 1024;
    var MAX_EXTRACTED_MEDIA_BYTES = MAX_ZIP_ENTRY_BYTES * 4;

    function unsupported(message) {
        throw new Error(message);
    }

    // ------------------------------------------------------------------
    // Byte helpers
    // ------------------------------------------------------------------

    function u16be(bytes, offset) {
        return (bytes[offset] << 8) | bytes[offset + 1];
    }

    function u32be(bytes, offset) {
        return ((bytes[offset] << 24) | (bytes[offset + 1] << 16) |
            (bytes[offset + 2] << 8) | bytes[offset + 3]) >>> 0;
    }

    function u48be(bytes, offset) {
        var high = u16be(bytes, offset);
        var low = u32be(bytes, offset + 2);
        return high * 0x100000000 + low;
    }

    function u64be(bytes, offset) {
        var high = u32be(bytes, offset);
        var low = u32be(bytes, offset + 4);
        return high * 0x100000000 + low;
    }

    // Zip structures are little-endian; SQLite headers are big-endian.
    function u16le(bytes, offset) {
        return bytes[offset] | (bytes[offset + 1] << 8);
    }

    function u32le(bytes, offset) {
        return (bytes[offset] | (bytes[offset + 1] << 8) |
            (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24)) >>> 0;
    }

    function u64le(bytes, offset) {
        return u32le(bytes, offset) + u32le(bytes, offset + 4) * 0x100000000;
    }

    var utf8Decoder = new TextDecoder("utf-8");

    // ------------------------------------------------------------------
    // CRC32 (zip writing)
    // ------------------------------------------------------------------

    var CRC_TABLE = (function () {
        var table = new Uint32Array(256);
        for (var n = 0; n < 256; n++) {
            var c = n;
            for (var k = 0; k < 8; k++) {
                c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
            }
            table[n] = c >>> 0;
        }
        return table;
    })();

    function crc32(bytes) {
        var crc = 0xFFFFFFFF;
        for (var i = 0; i < bytes.length; i++) {
            crc = CRC_TABLE[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
        }
        return (crc ^ 0xFFFFFFFF) >>> 0;
    }

    // ------------------------------------------------------------------
    // Zstandard decompression, written from RFC 8878 (same decoder as
    // tools/kindle_zstd.py). Anki's default export compresses the collection,
    // the media list and every media file with it, and browsers cannot.
    // Dictionaries are not supported, and an optional content checksum is
    // skipped: the zip entry around the data already has a CRC.
    // ------------------------------------------------------------------

    var ZSTD_MAX_BLOCK = 128 * 1024;

    function damaged(what) {
        unsupported("damaged zstd " + what);
    }

    // [base, extra bits] per code. Codes below `first` stand for themselves.
    function zstdLengths(first, base, longer) {
        var list = [];
        for (var i = 0; i < first; i++) list.push([base + i, 0]);
        return list.concat(longer);
    }
    var ZSTD_LITERAL_LENGTHS = zstdLengths(16, 0, [
        [16, 1], [18, 1], [20, 1], [22, 1], [24, 2], [28, 2], [32, 3], [40, 3], [48, 4],
        [64, 6], [128, 7], [256, 8], [512, 9], [1024, 10], [2048, 11], [4096, 12],
        [8192, 13], [16384, 14], [32768, 15], [65536, 16]]);
    var ZSTD_MATCH_LENGTHS = zstdLengths(32, 3, [
        [35, 1], [37, 1], [39, 1], [41, 1], [43, 2], [47, 2], [51, 3], [59, 3], [67, 4],
        [83, 4], [99, 5], [131, 7], [259, 8], [515, 9], [1027, 10], [2051, 11], [4099, 12],
        [8195, 13], [16387, 14], [32771, 15], [65539, 16]]);

    function bitLength(value) {
        return 32 - Math.clz32(value);
    }

    // `count` (up to 24) bits at bit `position`, lowest bit first; bytes past
    // the end read as zero.
    function bitsAt(bytes, position, count) {
        var at = position >>> 3;
        var word = (bytes[at] | (bytes[at + 1] << 8) |
            (bytes[at + 2] << 16) | (bytes[at + 3] << 24)) >>> (position & 7);
        return word & ((1 << count) - 1);
    }

    function fseTable(counts, accuracy) {
        var size = 1 << accuracy;
        var symbols = new Uint8Array(size);
        var upcoming = [];
        var high = size;
        var symbol;
        for (symbol = 0; symbol < counts.length; symbol++) {
            if (counts[symbol] === -1) {
                symbols[--high] = symbol;
                upcoming.push(1);
            } else {
                upcoming.push(counts[symbol]);
            }
        }
        var step = (size >> 1) + (size >> 3) + 3;
        var position = 0;
        for (symbol = 0; symbol < counts.length; symbol++) {
            for (var i = 0; i < counts[symbol]; i++) {
                symbols[position] = symbol;
                do {
                    position = (position + step) & (size - 1);
                } while (position >= high);
            }
        }
        if (position !== 0) damaged("table");
        var bits = new Uint8Array(size);
        var next = new Uint16Array(size);
        for (var state = 0; state < size; state++) {
            var number = upcoming[symbols[state]]++;
            bits[state] = accuracy + 1 - bitLength(number);
            next[state] = (number << bits[state]) - size;
        }
        return { symbols: symbols, bits: bits, next: next, accuracy: accuracy };
    }

    function repeated(pairs) {
        var list = [];
        pairs.forEach(function (pair) {
            for (var i = 0; i < pair[1]; i++) list.push(pair[0]);
        });
        return list;
    }
    var ZSTD_PREDEFINED = {
        literals: fseTable(repeated([[4, 1], [3, 1], [2, 11], [1, 3], [2, 9], [3, 1], [2, 1], [1, 5], [-1, 4]]), 6),
        offsets: fseTable(repeated([[1, 6], [2, 3], [1, 15], [-1, 5]]), 5),
        matches: fseTable(repeated([[1, 1], [4, 1], [3, 1], [2, 6], [1, 37], [-1, 7]]), 6),
    };

    function readFseTable(data, start, end, maxAccuracy, maxSymbol) {
        var bytes = data.subarray(start, end);
        var accuracy = bitsAt(bytes, 0, 4) + 5;
        if (accuracy > maxAccuracy) damaged("table");
        var position = 4;
        var remaining = 1 << accuracy;
        var counts = [];
        while (remaining > 0) {
            if (counts.length > maxSymbol) damaged("table");
            // The value is 0..remaining+1; the smallest ones take one bit less.
            var bits = bitLength(remaining + 1);
            var value = bitsAt(bytes, position, bits);
            var low = value & ((1 << (bits - 1)) - 1);
            var spare = (1 << bits) - 2 - remaining;
            if (low < spare) {
                value = low;
                position += bits - 1;
            } else {
                if (value !== low) value -= spare;
                position += bits;
            }
            var count = value - 1;
            counts.push(count);
            remaining -= Math.abs(count);
            if (count === 0) {
                var repeat;
                do {
                    repeat = bitsAt(bytes, position, 2);
                    position += 2;
                    for (var i = 0; i < repeat; i++) counts.push(0);
                } while (repeat === 3);
            }
        }
        var offset = start + ((position + 7) >>> 3);
        if (remaining < 0 || counts.length > maxSymbol + 1 || offset > end) damaged("table");
        return { table: fseTable(counts, accuracy), offset: offset };
    }

    // A bit stream read from its last bit to its first. Bits before the
    // start read as zero and leave `left` negative.
    function BackwardBits(bytes) {
        var last = bytes.length ? bytes[bytes.length - 1] : 0;
        if (!last) damaged("bit stream");
        this.bytes = bytes;
        this.left = bytes.length * 8 - 9 + bitLength(last);
    }
    BackwardBits.prototype.peek = function (count) {
        var position = this.left - count;
        if (position >= 0) return bitsAt(this.bytes, position, count);
        return this.left > 0 ? bitsAt(this.bytes, 0, this.left) << -position : 0;
    };
    BackwardBits.prototype.take = function (count) {
        var value;
        if (count > 24) {
            value = this.take(count - 16) * 65536;
            return value + this.take(16);
        }
        value = this.peek(count);
        this.left -= count;
        return value;
    };

    function huffmanWeights(data) {
        // Weights written as an FSE stream read by two alternating states.
        var read = readFseTable(data, 0, data.length, 6, 255);
        var table = read.table;
        var stream = new BackwardBits(data.subarray(read.offset));
        var states = [stream.take(table.accuracy), stream.take(table.accuracy)];
        if (stream.left < 0) damaged("weights");
        var weights = [];
        for (var turn = 0; ; turn = 1 - turn) {
            var state = states[turn];
            weights.push(table.symbols[state]);
            if (weights.length > 254) damaged("weights");
            if (stream.left < table.bits[state]) {
                weights.push(table.symbols[states[1 - turn]]);
                return weights;
            }
            states[turn] = table.next[state] + stream.take(table.bits[state]);
        }
    }

    function readHuffmanTable(data, start, end) {
        if (start >= end) damaged("literals");
        var header = data[start];
        var offset = start + 1;
        var weights = [];
        var i;
        if (header < 128) {
            if (offset + header > end) damaged("literals");
            weights = huffmanWeights(data.subarray(offset, offset + header));
            offset += header;
        } else {
            var count = header - 127;
            if (offset + ((count + 1) >> 1) > end) damaged("literals");
            for (i = 0; i < count; i++) {
                var pair = data[offset + (i >> 1)];
                weights.push(i & 1 ? pair & 15 : pair >> 4);
            }
            offset += (count + 1) >> 1;
        }
        var total = 0;
        weights.forEach(function (weight) {
            if (weight) total += 1 << (weight - 1);
        });
        var width = bitLength(total);
        // The last weight is not written: it fills the table up to a power of two.
        var missing = (1 << width) - total;
        if (!total || width > 11 || (missing & (missing - 1))) damaged("weights");
        weights.push(bitLength(missing));
        var symbols = new Uint8Array(1 << width);
        var lengths = new Uint8Array(1 << width);
        var filled = 0;
        for (var weight = 1; weight <= width; weight++) {
            for (i = 0; i < weights.length; i++) {
                if (weights[i] === weight) {
                    var stop = filled + (1 << (weight - 1));
                    symbols.fill(i, filled, stop);
                    lengths.fill(width + 1 - weight, filled, stop);
                    filled = stop;
                }
            }
        }
        if (filled !== 1 << width) damaged("weights");
        return { symbols: symbols, lengths: lengths, width: width, offset: offset };
    }

    function huffmanStream(table, data, out, start, end) {
        var stream = new BackwardBits(data);
        for (var i = start; i < end; i++) {
            var index = stream.peek(table.width);
            out[i] = table.symbols[index];
            stream.left -= table.lengths[index];
        }
        if (stream.left !== 0) damaged("literals");
    }

    function ZstdOutput(maxSize, expected) {
        this.maxSize = maxSize;
        this.bytes = new Uint8Array(Math.min(maxSize, Math.max(expected, 4096)));
        this.length = 0;
    }
    ZstdOutput.prototype.reserve = function (extra) {
        var needed = this.length + extra;
        if (needed > this.maxSize) unsupported("too large to read");
        if (needed > this.bytes.length) {
            var larger = new Uint8Array(Math.min(this.maxSize, Math.max(needed, this.bytes.length * 2)));
            larger.set(this.bytes.subarray(0, this.length));
            this.bytes = larger;
        }
    };
    ZstdOutput.prototype.append = function (bytes) {
        this.reserve(bytes.length);
        this.bytes.set(bytes, this.length);
        this.length += bytes.length;
    };
    ZstdOutput.prototype.repeat = function (value, count) {
        this.reserve(count);
        this.bytes.fill(value, this.length, this.length + count);
        this.length += count;
    };

    // What one block hands to the next inside a frame.
    function ZstdFrame(out) {
        this.out = out;
        this.start = out.length;
        this.huffman = null;
        this.tables = {};
        this.repeats = [1, 4, 8];
    }

    ZstdFrame.prototype.literals = function (data, start, end) {
        var kind = data[start] & 3;
        var format = (data[start] >> 2) & 3;
        var size, offset, stop, literals;
        if (kind < 2) { // raw, or one byte repeated
            if (format === 1) {
                size = (data[start] >> 4) | (data[start + 1] << 4);
                offset = start + 2;
            } else if (format === 3) {
                size = (data[start] >> 4) | (data[start + 1] << 4) | (data[start + 2] << 12);
                offset = start + 3;
            } else {
                size = data[start] >> 3;
                offset = start + 1;
            }
            stop = offset + (kind === 0 ? size : 1);
            if (!(stop <= end) || size > ZSTD_MAX_BLOCK) damaged("literals");
            literals = kind === 0 ? data.subarray(offset, stop) : new Uint8Array(size).fill(data[offset]);
            return { bytes: literals, offset: stop };
        }
        var header = Math.max(3, format + 2);
        var bits = [10, 10, 14, 18][format];
        if (start + header > end) damaged("literals");
        var head = data.subarray(start, start + header);
        size = bitsAt(head, 4, bits);
        offset = start + header;
        stop = offset + bitsAt(head, 4 + bits, bits);
        if (stop > end || size > ZSTD_MAX_BLOCK) damaged("literals");
        if (kind === 2) {
            this.huffman = readHuffmanTable(data, offset, stop);
            offset = this.huffman.offset;
        }
        if (!this.huffman) damaged("literals");
        literals = new Uint8Array(size);
        if (format === 0) {
            huffmanStream(this.huffman, data.subarray(offset, stop), literals, 0, size);
            return { bytes: literals, offset: stop };
        }
        var share = (size + 3) >> 2;
        if (offset + 6 > stop || share * 3 > size) damaged("literals");
        var cursor = offset + 6;
        for (var i = 0; i < 4; i++) {
            var following = i < 3 ? cursor + u16le(data, offset + i * 2) : stop;
            if (following > stop) damaged("literals");
            huffmanStream(this.huffman, data.subarray(cursor, following), literals,
                share * i, i < 3 ? share * (i + 1) : size);
            cursor = following;
        }
        return { bytes: literals, offset: stop };
    };

    ZstdFrame.prototype.table = function (name, mode, data, start, end, maxAccuracy, maxSymbol) {
        if (mode === 0) {
            this.tables[name] = ZSTD_PREDEFINED[name];
        } else if (mode === 1) {
            if (start >= end || data[start] > maxSymbol) damaged("sequences");
            this.tables[name] = { symbols: [data[start]], bits: [0], next: [0], accuracy: 0 };
            return start + 1;
        } else if (mode === 2) {
            var read = readFseTable(data, start, end, maxAccuracy, maxSymbol);
            this.tables[name] = read.table;
            return read.offset;
        } else if (!this.tables[name]) {
            damaged("sequences");
        }
        return start;
    };

    ZstdFrame.prototype.block = function (data, start, end) {
        if (start >= end) damaged("block");
        var literals = this.literals(data, start, end);
        var offset = literals.offset;
        if (offset >= end) damaged("block");
        var count = data[offset++];
        if (count === 255) {
            count = u16le(data, offset) + 0x7F00;
            offset += 2;
        } else if (count >= 128) {
            count = ((count - 128) << 8) + data[offset];
            offset += 1;
        }
        if (count === 0) {
            this.out.append(literals.bytes);
            return;
        }
        if (offset >= end) damaged("sequences");
        var modes = data[offset];
        offset = this.table("literals", modes >> 6, data, offset + 1, end, 9, 35);
        offset = this.table("offsets", (modes >> 4) & 3, data, offset, end, 8, 31);
        offset = this.table("matches", (modes >> 2) & 3, data, offset, end, 9, 52);
        this.sequences(data.subarray(offset, end), count, literals.bytes);
    };

    ZstdFrame.prototype.sequences = function (data, count, literals) {
        var literalTable = this.tables.literals;
        var offsetTable = this.tables.offsets;
        var matchTable = this.tables.matches;
        var stream = new BackwardBits(data);
        var literalState = stream.take(literalTable.accuracy);
        var offsetState = stream.take(offsetTable.accuracy);
        var matchState = stream.take(matchTable.accuracy);
        var repeats = this.repeats;
        var out = this.out;
        var used = 0;
        // A block never holds more than this, so there is room for all of it.
        var limit = out.length + ZSTD_MAX_BLOCK;
        out.reserve(Math.min(ZSTD_MAX_BLOCK, out.maxSize - out.length));
        for (;;) {
            var code = offsetTable.symbols[offsetState];
            var value = Math.pow(2, code) + stream.take(code);
            var length = ZSTD_MATCH_LENGTHS[matchTable.symbols[matchState]];
            var matchLength = length[0] + stream.take(length[1]);
            length = ZSTD_LITERAL_LENGTHS[literalTable.symbols[literalState]];
            var literalLength = length[0] + stream.take(length[1]);

            var distance;
            if (value > 3) {
                distance = value - 3;
                repeats[2] = repeats[1];
                repeats[1] = repeats[0];
                repeats[0] = distance;
            } else {
                if (literalLength === 0) value += 1;
                distance = value === 4 ? repeats[0] - 1 : repeats[value - 1];
                if (value > 2) repeats[2] = repeats[1];
                if (value > 1) repeats[1] = repeats[0];
                repeats[0] = distance;
            }

            var source = out.length + literalLength - distance;
            var end = out.length + literalLength + matchLength;
            if (distance < 1 || source < this.start || used + literalLength > literals.length ||
                stream.left < 0 || end > limit) {
                damaged("sequences");
            }
            if (end > out.maxSize) unsupported("too large to read");
            var bytes = out.bytes;
            var position = out.length;
            for (var i = 0; i < literalLength; i++) bytes[position++] = literals[used++];
            while (position < end) bytes[position++] = bytes[source++];
            out.length = end;

            if (--count === 0) break;
            literalState = literalTable.next[literalState] + stream.take(literalTable.bits[literalState]);
            matchState = matchTable.next[matchState] + stream.take(matchTable.bits[matchState]);
            offsetState = offsetTable.next[offsetState] + stream.take(offsetTable.bits[offsetState]);
        }
        if (stream.left !== 0 || out.length + literals.length - used > limit) damaged("sequences");
        out.append(literals.subarray(used));
    };

    // Decompress every frame in `data`; refuse to grow past `maxSize`.
    function unzstd(data, maxSize) {
        var out = new ZstdOutput(maxSize, data.length * 2);
        var offset = 0;
        var seen = false;
        while (offset < data.length) {
            var magic = data.length - offset >= 4 ? u32le(data, offset) : 0;
            if (magic >>> 4 === 0x184D2A5 && data.length - offset >= 8) { // skippable frame
                offset += 8 + u32le(data, offset + 4);
                continue;
            }
            if (magic !== 0xFD2FB528 || data.length - offset < 6) unsupported("not zstd data");
            seen = true;
            var descriptor = data[offset + 4];
            offset += 5;
            var singleSegment = descriptor & 0x20;
            if (descriptor & 0x08) unsupported("unknown zstd frame");
            if (!singleSegment) offset += 1; // window size; the output stays in memory anyway
            for (var d = [0, 1, 2, 4][descriptor & 3]; d > 0; d--) {
                if (data[offset++]) unsupported("zstd dictionaries are not supported");
            }
            var sizeBytes = [singleSegment ? 1 : 0, 2, 4, 8][descriptor >> 6];
            var declared = sizeBytes === 2 ? 256 : 0;
            for (var s = 0; s < sizeBytes; s++) declared += data[offset++] * Math.pow(2, 8 * s);
            var frame = new ZstdFrame(out);
            for (var last = false; !last;) {
                if (offset + 3 > data.length) unsupported("zstd data ends too early");
                last = !!(data[offset] & 1);
                var kind = (data[offset] >> 1) & 3;
                var size = (data[offset] >> 3) | (data[offset + 1] << 5) | (data[offset + 2] << 13);
                offset += 3;
                var stop = offset + (kind === 1 ? 1 : size);
                if (stop > data.length) unsupported("zstd data ends too early");
                if (kind === 3 || size > ZSTD_MAX_BLOCK) damaged("block");
                if (kind === 0) out.append(data.subarray(offset, stop));
                else if (kind === 1) out.repeat(data[offset], size);
                else frame.block(data, offset, stop);
                offset = stop;
            }
            if (sizeBytes && out.length - frame.start !== declared) damaged("frame");
            if (descriptor & 0x04) {
                offset += 4;
                if (offset > data.length) unsupported("zstd data ends too early");
            }
        }
        if (!seen) unsupported("not zstd data");
        // A copy when there is spare room, so that it is not kept in memory.
        return out.length < out.bytes.length ? out.bytes.slice(0, out.length) : out.bytes;
    }

    // ------------------------------------------------------------------
    // Zip reader
    // ------------------------------------------------------------------

    function inflateRaw(data) {
        if (typeof DecompressionStream === "undefined") {
            return Promise.reject(new Error(
                "this browser cannot unzip .apkg files; please update it or use the desktop converter"));
        }
        var stream = new Blob([data]).stream()
            .pipeThrough(new DecompressionStream("deflate-raw"));
        return new Response(stream).arrayBuffer().then(function (buffer) {
            return new Uint8Array(buffer);
        });
    }

    function findEocd(bytes) {
        var lowest = Math.max(0, bytes.length - (22 + 65535));
        for (var i = bytes.length - 22; i >= lowest; i--) {
            if (bytes[i] === 0x50 && bytes[i + 1] === 0x4B &&
                bytes[i + 2] === 0x05 && bytes[i + 3] === 0x06) {
                return i;
            }
        }
        return -1;
    }

    function parseCentralDirectory(bytes) {
        var eocd = findEocd(bytes);
        if (eocd < 0) {
            unsupported("not a zip archive");
        }
        var totalEntries = u16le(bytes, eocd + 10);
        var cdSize = u32le(bytes, eocd + 12);
        var cdOffset = u32le(bytes, eocd + 16);
        if (totalEntries === 0xFFFF || cdSize === 0xFFFFFFFF || cdOffset === 0xFFFFFFFF) {
            // Zip64: the locator sits directly before the EOCD record.
            var locator = eocd - 20;
            if (locator < 0 || bytes[locator] !== 0x50 || bytes[locator + 1] !== 0x4B ||
                bytes[locator + 2] !== 0x06 || bytes[locator + 3] !== 0x07) {
                unsupported("zip64 archive locator not found");
            }
            var zip64Offset = u64le(bytes, locator + 8);
            if (u32le(bytes, zip64Offset) !== 0x06064B50) {
                unsupported("zip64 end of central directory not found");
            }
            totalEntries = u64le(bytes, zip64Offset + 32);
            cdSize = u64le(bytes, zip64Offset + 40);
            cdOffset = u64le(bytes, zip64Offset + 48);
        }
        var entries = [];
        var offset = cdOffset;
        for (var index = 0; index < totalEntries; index++) {
            if (offset + 46 > bytes.length || u32le(bytes, offset) !== 0x02014B50) {
                unsupported("corrupted zip central directory");
            }
            var flags = u16le(bytes, offset + 8);
            var method = u16le(bytes, offset + 10);
            var compSize = u32le(bytes, offset + 20);
            var uncompSize = u32le(bytes, offset + 24);
            var nameLen = u16le(bytes, offset + 28);
            var extraLen = u16le(bytes, offset + 30);
            var commentLen = u16le(bytes, offset + 32);
            var localOffset = u32le(bytes, offset + 42);
            var extraStart = offset + 46 + nameLen;
            if (compSize === 0xFFFFFFFF || uncompSize === 0xFFFFFFFF || localOffset === 0xFFFFFFFF) {
                var cursor = extraStart;
                var extraEnd = extraStart + extraLen;
                while (cursor + 4 <= extraEnd) {
                    var headerId = u16le(bytes, cursor);
                    var fieldSize = u16le(bytes, cursor + 2);
                    if (headerId === 0x0001) {
                        var field = cursor + 4;
                        if (uncompSize === 0xFFFFFFFF && field + 8 <= extraEnd) {
                            uncompSize = u64le(bytes, field);
                            field += 8;
                        }
                        if (compSize === 0xFFFFFFFF && field + 8 <= extraEnd) {
                            compSize = u64le(bytes, field);
                            field += 8;
                        }
                        if (localOffset === 0xFFFFFFFF && field + 8 <= extraEnd) {
                            localOffset = u64le(bytes, field);
                            field += 8;
                        }
                        break;
                    }
                    cursor += 4 + fieldSize;
                }
            }
            var nameBytes = bytes.subarray(offset + 46, offset + 46 + nameLen);
            var name = utf8Decoder.decode(nameBytes);
            entries.push({
                name: name,
                flags: flags,
                method: method,
                compSize: compSize,
                uncompSize: uncompSize,
                localOffset: localOffset,
            });
            offset = extraStart + extraLen + commentLen;
        }
        return entries;
    }

    function ZipReader(bytes) {
        this.bytes = bytes;
        this.entries = parseCentralDirectory(bytes);
        this.byName = Object.create(null);
        for (var i = 0; i < this.entries.length; i++) {
            var entry = this.entries[i];
            if (!(entry.name in this.byName)) {
                this.byName[entry.name] = entry;
            }
        }
    }

    ZipReader.prototype.has = function (name) {
        return name in this.byName;
    };

    ZipReader.prototype.read = function (name) {
        var entry = this.byName[name];
        if (!entry) {
            return Promise.reject(new Error("zip entry " + name + " not found"));
        }
        return this.readEntry(entry);
    };

    ZipReader.prototype.readEntry = function (entry) {
        if (entry.uncompSize > MAX_ZIP_ENTRY_BYTES) {
            return Promise.reject(new Error(
                "zip entry " + entry.name + " is too large to read"));
        }
        if (entry.flags & 0x0001) {
            return Promise.reject(new Error(
                "zip entry " + entry.name + " is encrypted"));
        }
        var bytes = this.bytes;
        var local = entry.localOffset;
        if (local + 30 > bytes.length || u32le(bytes, local) !== 0x04034B50) {
            return Promise.reject(new Error(
                "corrupted zip local header for " + entry.name));
        }
        var nameLen = u16le(bytes, local + 26);
        var extraLen = u16le(bytes, local + 28);
        var start = local + 30 + nameLen + extraLen;
        var data = bytes.subarray(start, start + entry.compSize);
        if (entry.method === 0) {
            return Promise.resolve(data);
        }
        if (entry.method !== 8) {
            return Promise.reject(new Error(
                "zip entry " + entry.name + " uses unsupported compression " + entry.method));
        }
        return inflateRaw(data);
    };

    // ------------------------------------------------------------------
    // Zip writer (stored entries; deflate adds nothing for images and is
    // unnecessary for the JSON the Kindle unpacks seconds later)
    // ------------------------------------------------------------------

    function dosDateTime(date) {
        date = date || new Date();
        var year = Math.max(1980, date.getFullYear());
        var dosTime = (date.getHours() << 11) | (date.getMinutes() << 5) | (date.getSeconds() >> 1);
        var dosDate = ((year - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
        return { time: dosTime & 0xFFFF, date: dosDate & 0xFFFF };
    }

    function ZipWriter() {
        this.files = [];
    }

    ZipWriter.prototype.add = function (name, data) {
        if (this.files.length >= 0xFFFF) {
            unsupported("too many files for a zip archive");
        }
        data = data instanceof Uint8Array ? data : new TextEncoder().encode(String(data));
        if (data.length > MAX_ZIP_ENTRY_BYTES) {
            unsupported("file " + name + " is too large to store");
        }
        this.files.push({ name: name, data: data, crc: crc32(data), stamp: dosDateTime() });
    };

    ZipWriter.prototype.finish = function () {
        var parts = [];
        var centralParts = [];
        var offset = 0;
        var encoder = new TextEncoder();
        for (var i = 0; i < this.files.length; i++) {
            var file = this.files[i];
            var nameBytes = encoder.encode(file.name);
            var needsUtf8 = /[^\x00-\x7F]/.test(file.name);
            var flags = needsUtf8 ? 0x0800 : 0;
            var local = new Uint8Array(30 + nameBytes.length);
            var view = new DataView(local.buffer);
            view.setUint32(0, 0x04034B50, true);
            view.setUint16(4, 20, true);
            view.setUint16(6, flags, true);
            view.setUint16(8, 0, true); // stored
            view.setUint16(10, file.stamp.time, true);
            view.setUint16(12, file.stamp.date, true);
            view.setUint32(14, file.crc, true);
            view.setUint32(18, file.data.length, true);
            view.setUint32(22, file.data.length, true);
            view.setUint16(26, nameBytes.length, true);
            view.setUint16(28, 0, true);
            local.set(nameBytes, 30);
            parts.push(local, file.data);

            var central = new Uint8Array(46 + nameBytes.length);
            var cview = new DataView(central.buffer);
            cview.setUint32(0, 0x02014B50, true);
            cview.setUint16(4, 20, true);
            cview.setUint16(6, 20, true);
            cview.setUint16(8, flags, true);
            cview.setUint16(10, 0, true);
            cview.setUint16(12, file.stamp.time, true);
            cview.setUint16(14, file.stamp.date, true);
            cview.setUint32(16, file.crc, true);
            cview.setUint32(20, file.data.length, true);
            cview.setUint32(24, file.data.length, true);
            cview.setUint16(28, nameBytes.length, true);
            cview.setUint32(42, offset, true);
            central.set(nameBytes, 46);
            centralParts.push(central);

            offset += local.length + file.data.length;
        }
        var centralStart = offset;
        for (var j = 0; j < centralParts.length; j++) {
            offset += centralParts[j].length;
        }
        var end = new Uint8Array(22);
        var eview = new DataView(end.buffer);
        eview.setUint32(0, 0x06054B50, true);
        eview.setUint16(8, this.files.length, true);
        eview.setUint16(10, this.files.length, true);
        eview.setUint32(12, offset - centralStart, true);
        eview.setUint32(16, centralStart, true);
        parts.push.apply(parts, centralParts);
        parts.push(end);
        var total = 0;
        for (var k = 0; k < parts.length; k++) total += parts[k].length;
        var out = new Uint8Array(total);
        var position = 0;
        for (var m = 0; m < parts.length; m++) {
            out.set(parts[m], position);
            position += parts[m].length;
        }
        return out;
    };

    // ------------------------------------------------------------------
    // Minimal read-only SQLite parser (table b-trees only)
    // ------------------------------------------------------------------

    function readVarint(bytes, offset) {
        var value = 0n;
        for (var i = 0; i < 8; i++) {
            var byte = bytes[offset + i];
            value = (value << 7n) | BigInt(byte & 0x7F);
            if (!(byte & 0x80)) {
                return { value: value, next: offset + i + 1 };
            }
        }
        value = (value << 8n) | BigInt(bytes[offset + 8]);
        return { value: value, next: offset + 9 };
    }

    function signedInt(bytes, offset, length) {
        var value = 0n;
        for (var i = 0; i < length; i++) {
            value = (value << 8n) | BigInt(bytes[offset + i]);
        }
        if (length < 8) {
            var bits = BigInt(length * 8);
            if (value >= (1n << (bits - 1n))) {
                value -= (1n << bits);
            }
        } else {
            value = BigInt.asIntN(64, value);
        }
        return Number(value);
    }

    var SERIAL_FIXED = { 1: 1, 2: 2, 3: 3, 4: 4, 5: 6, 6: 8, 7: 8, 8: 0, 9: 0 };

    function decodeRecord(payload) {
        var headerSize = Number(readVarint(payload, 0).value);
        var types = [];
        var cursor = readVarint(payload, 0).next;
        while (cursor < headerSize) {
            var type = readVarint(payload, cursor);
            types.push(Number(type.value));
            cursor = type.next;
        }
        var body = headerSize;
        var row = [];
        var floatView = new DataView(payload.buffer, payload.byteOffset, payload.byteLength);
        for (var i = 0; i < types.length; i++) {
            var serial = types[i];
            if (serial === 0) {
                row.push(null);
            } else if (serial >= 1 && serial <= 6) {
                row.push(signedInt(payload, body, SERIAL_FIXED[serial]));
                body += SERIAL_FIXED[serial];
            } else if (serial === 7) {
                row.push(floatView.getFloat64(body, false));
                body += 8;
            } else if (serial === 8) {
                row.push(0);
            } else if (serial === 9) {
                row.push(1);
            } else if (serial >= 12 && serial % 2 === 0) {
                var blobLength = (serial - 12) / 2;
                row.push(payload.subarray(body, body + blobLength));
                body += blobLength;
            } else if (serial >= 13) {
                var textLength = (serial - 13) / 2;
                row.push(utf8Decoder.decode(payload.subarray(body, body + textLength)));
                body += textLength;
            } else {
                unsupported("corrupted sqlite record");
            }
        }
        return row;
    }

    // One cell's record. Its start is in the page; a long one continues in a
    // chain of overflow pages.
    function readPayload(bytes, pageSize, usable, start, length, maxLocal) {
        var localLength = length;
        if (length > maxLocal) {
            var minLocal = Math.floor((usable - 12) * 32 / 255) - 23;
            var candidate = minLocal + ((length - minLocal) % (usable - 4));
            localLength = candidate <= maxLocal ? candidate : minLocal;
        }
        if (localLength === length) {
            return bytes.subarray(start, start + length);
        }
        var overflowPage = u32be(bytes, start + localLength);
        var payload = new Uint8Array(length);
        payload.set(bytes.subarray(start, start + localLength), 0);
        var filled = localLength;
        var hopGuard = 0;
        while (filled < length) {
            if (++hopGuard > 10000000 || overflowPage === 0) {
                unsupported("corrupted sqlite overflow chain");
            }
            var overflowBase = (overflowPage - 1) * pageSize;
            overflowPage = u32be(bytes, overflowBase);
            var chunk = Math.min(usable - 4, length - filled);
            payload.set(bytes.subarray(overflowBase + 4, overflowBase + 4 + chunk), filled);
            filled += chunk;
        }
        return payload;
    }

    // Visit every record of a table: visit(rowid, payload), with a null rowid
    // for a WITHOUT ROWID table, whose records sit in an index b-tree.
    function walkBtree(bytes, pageSize, reserved, pageNumber, visit) {
        // Iterative walk with an explicit stack so hundred-thousand-row
        // collections cannot overflow the call stack.
        var usable = pageSize - reserved;
        var maxIndexLocal = Math.floor((usable - 12) * 64 / 255) - 23;
        var stack = [pageNumber];
        var guard = 0;
        function visitIndexCell(cell) {
            var length = readVarint(bytes, cell);
            visit(null, readPayload(bytes, pageSize, usable, length.next, Number(length.value), maxIndexLocal));
        }
        while (stack.length) {
            if (++guard > 10000000) {
                unsupported("sqlite table walk exceeded a sane page budget");
            }
            var page = stack.pop();
            var base = (page - 1) * pageSize;
            var header = base + (page === 1 ? 100 : 0);
            var type = bytes[header];
            var cellCount = u16be(bytes, header + 3);
            var c;
            if (type === 0x05 || type === 0x02) { // interior page of a table or an index
                var pointers = header + 12;
                var children = [];
                for (c = 0; c < cellCount; c++) {
                    var pointer = base + u16be(bytes, pointers + c * 2);
                    children.push(u32be(bytes, pointer));
                    if (type === 0x02) {
                        visitIndexCell(pointer + 4);
                    }
                }
                children.push(u32be(bytes, header + 8));
                for (var d = children.length - 1; d >= 0; d--) {
                    stack.push(children[d]);
                }
            } else if (type === 0x0D || type === 0x0A) { // leaf page of a table or an index
                for (c = 0; c < cellCount; c++) {
                    var cell = base + u16be(bytes, header + 8 + c * 2);
                    if (type === 0x0A) {
                        visitIndexCell(cell);
                        continue;
                    }
                    var length = readVarint(bytes, cell);
                    var rowid = readVarint(bytes, length.next);
                    visit(Number(rowid.value),
                        readPayload(bytes, pageSize, usable, rowid.next, Number(length.value), usable - 35));
                }
            } else {
                unsupported("unexpected sqlite page type " + type);
            }
        }
    }

    function parseColumns(sql) {
        var open = sql.indexOf("(");
        var close = sql.lastIndexOf(")");
        if (open < 0 || close <= open) {
            return [];
        }
        // Real Anki exports annotate every column with ordinal comments
        // (e.g. "/* 0 */ guid text not null"); strip comments and quoted
        // literals before splitting, or the name match fails.
        var body = sql.slice(open + 1, close)
            .replace(/\/\*[\s\S]*?\*\//g, " ")
            .replace(/--[^\r\n]*/g, " ")
            .replace(/'(?:[^']|'')*'/g, "''");
        var columns = [];
        var depth = 0;
        var current = "";
        for (var i = 0; i < body.length; i++) {
            var ch = body[i];
            if (ch === "(") depth++;
            if (ch === ")") depth--;
            if (ch === "," && depth === 0) {
                columns.push(current);
                current = "";
            } else {
                current += ch;
            }
        }
        columns.push(current);
        var names = [];
        var skip = /^(primary|unique|check|foreign|constraint)\b/i;
        var quoted = /^\s*(?:"([^"]+)"|`([^`]+)`|\[([^\]]+)\]|([A-Za-z_][A-Za-z0-9_$]*))/;
        for (var c = 0; c < columns.length; c++) {
            var definition = columns[c].trim();
            if (!definition || skip.test(definition)) {
                continue;
            }
            var match = quoted.exec(definition);
            if (!match) {
                unsupported("cannot parse sqlite column " + definition);
            }
            names.push({
                name: match[1] || match[2] || match[3] || match[4],
                // A rowid-alias column stores NULL in the record; the real
                // value lives in the b-tree cell's rowid.
                isRowidAlias: /\sinteger\s(?:.*\s)?primary\s+key/i.test(definition),
            });
        }
        return names;
    }

    function SQLite(bytes) {
        if (bytes.length < 100 || utf8Decoder.decode(bytes.subarray(0, 16)) !== "SQLite format 3\u0000") {
            unsupported("not a sqlite database");
        }
        var pageSize = u16be(bytes, 16);
        if (pageSize === 1) {
            pageSize = 65536;
        }
        if (pageSize < 512 || (pageSize & (pageSize - 1)) !== 0) {
            unsupported("invalid sqlite page size");
        }
        var reserved = bytes[20];
        if (u32be(bytes, 56) !== 1) {
            unsupported("only UTF-8 sqlite databases are supported");
        }
        this.bytes = bytes;
        this.pageSize = pageSize;
        this.reserved = reserved;
        this._master = null;
    }

    SQLite.prototype.master = function () {
        if (this._master) {
            return this._master;
        }
        var self = this;
        var tables = {};
        walkBtree(this.bytes, this.pageSize, this.reserved, 1, function (rowid, payload) {
            var row = decodeRecord(payload);
            if (row.length >= 5 && row[0] === "table" && typeof row[4] === "string") {
                tables[row[1]] = { rootPage: Number(row[3]), sql: row[4] };
            }
        });
        this._master = tables;
        return tables;
    };

    SQLite.prototype.table = function (name) {
        var definition = this.master()[name];
        if (!definition) {
            return null;
        }
        var columns = parseColumns(definition.sql);
        var rows = [];
        walkBtree(this.bytes, this.pageSize, this.reserved, definition.rootPage, function (rowid, payload) {
            var values = decodeRecord(payload);
            var row = { rowid: rowid };
            for (var i = 0; i < columns.length; i++) {
                var column = columns[i];
                var value = i < values.length ? values[i] : null;
                row[column.name] = value === null && column.isRowidAlias ? rowid : value;
            }
            rows.push(row);
        });
        // Cells arrive in rowid order already; the sort keeps the guarantee
        // explicit for the col/notes/cards reads. A WITHOUT ROWID table has no
        // such order, and stores its key columns first: Anki declares them
        // first too, so the names above still fit.
        if (!/without\s+rowid\s*$/i.test(definition.sql)) {
            rows.sort(function (a, b) { return a.rowid - b.rowid; });
        }
        return { columns: columns.map(function (column) { return column.name; }), rows: rows };
    };

    // ------------------------------------------------------------------
    // Image size sniffing (PNG / GIF / JPEG headers)
    // ------------------------------------------------------------------

    function imageDimensions(data) {
        if (data.length >= 24 && data[0] === 0x89 && data[1] === 0x50 && data[2] === 0x4E && data[3] === 0x47) {
            return { width: u32be(data, 16), height: u32be(data, 20) };
        }
        if (data.length >= 10 && data[0] === 0x47 && data[1] === 0x49 && data[2] === 0x46) {
            return { width: data[6] | (data[7] << 8), height: data[8] | (data[9] << 8) };
        }
        if (data.length < 4 || data[0] !== 0xFF || data[1] !== 0xD8) {
            return null;
        }
        var sofMarkers = [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF];
        var offset = 2;
        while (offset + 9 < data.length) {
            while (offset < data.length && data[offset] !== 0xFF) offset++;
            while (offset < data.length && data[offset] === 0xFF) offset++;
            if (offset >= data.length) break;
            var marker = data[offset];
            offset += 1;
            if (marker === 0xD8 || marker === 0xD9 || (marker >= 0xD0 && marker <= 0xD7)) {
                continue;
            }
            if (offset + 2 > data.length) break;
            var length = u16be(data, offset);
            if (length < 2 || offset + length > data.length) break;
            if (sofMarkers.indexOf(marker) >= 0 && length >= 7) {
                return {
                    height: u16be(data, offset + 3),
                    width: u16be(data, offset + 5),
                };
            }
            offset += length;
        }
        return null;
    }

    return {
        MAX_ZIP_ENTRY_BYTES: MAX_ZIP_ENTRY_BYTES,
        ZipReader: ZipReader,
        ZipWriter: ZipWriter,
        SQLite: SQLite,
        crc32: crc32,
        unzstd: unzstd,
        imageDimensions: imageDimensions,
    };
});
