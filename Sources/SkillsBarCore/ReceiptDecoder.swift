import Foundation

/// Decodes stdout only. The caller decides whether the command succeeded.
public enum ReceiptDecoder {
    public enum Outcome {
        case complete(JSONNode)
        case recovered(JSONNode)
        case absent

        public var node: JSONNode? {
            switch self {
            case .complete(let node), .recovered(let node): return node
            case .absent: return nil
            }
        }
    }

    /// Accept whole JSON documents (including arrays) before looking for
    /// the first recoverable outer object among diagnostics.
    public static func decode(stdout: String) -> Outcome {
        let data = Data(stdout.utf8)
        if let object = try? JSONSerialization.jsonObject(with: data) {
            return .complete(JSONNode(object))
        }
        guard let node = ReceiptScanner(data: data).firstObject() else { return .absent }
        return .recovered(node)
    }
}

private struct ReceiptScanner {
    let data: Data

    func firstObject() -> JSONNode? {
        // Scan disjoint outer objects once. A recovered object remains pending
        // until the enclosing log quote closes or the line ends. This avoids
        // rescanning every remaining brace suffix in quoted output.
        var start: Data.Index?
        var depth = 0
        var inString = false
        var escaped = false
        var pendingRecovered: JSONNode?
        var index = data.startIndex
        while index < data.endIndex {
            let byte = data[index]
            // Log quotes cannot span lines; JSON candidate state must.
            if depth == 0, byte == 0x0A || byte == 0x0D {
                if let pendingRecovered { return pendingRecovered }
                inString = false
                escaped = false
                index = data.index(after: index)
                continue
            }
            if depth == 0, inString, !escaped, byte == 0x7B {
                let recovered = recoverObjectStarting(at: index)
                if recovered.validPrefix {
                    if pendingRecovered == nil { pendingRecovered = recovered.node }
                    index = recovered.end
                    continue
                }
                let skipped = skipMalformedQuotedBrace(at: index)
                if skipped.quoteClosed {
                    inString = false
                    escaped = false
                    pendingRecovered = nil
                }
                index = skipped.end
                continue
            }
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 {
                    inString = false
                    pendingRecovered = nil
                }
                index = data.index(after: index)
                continue
            }
            if byte == 0x22 { inString = true; index = data.index(after: index); continue }
            if byte == 0x7B {
                if depth == 0 { start = index }
                depth += 1
            } else if byte == 0x7D, depth > 0 {
                depth -= 1
                if depth == 0, let candidateStart = start {
                    let candidate = data.subdata(in: candidateStart..<(index + 1))
                    if let object = try? JSONSerialization.jsonObject(with: candidate) {
                        return JSONNode(object)
                    }
                    start = nil
                }
            }
            index = data.index(after: index)
        }
        return pendingRecovered
    }

    private func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    // Recovery candidates are scanned once and returned only when the
    // complete outer object is valid. Nested values cannot stand in for a
    // malformed or incomplete parent.
    private func recoverObjectStarting(at start: Data.Index) -> (end: Data.Index, node: JSONNode?, validPrefix: Bool) {
        var depth = 1
        var arrayDepth = 0
        var candidateInString = false
        var candidateEscaped = false
        var awaitingFirstMember = true
        var lastSignificantByte: UInt8 = 0x7B
        var index = data.index(after: start)
        while index < data.endIndex {
            let byte = data[index]
            if byte == 0x0A || byte == 0x0D {
                // A raw newline invalidates a JSON string. Elsewhere it is
                // whitespace, except when a new object cannot continue the
                // current top-level value and starts a separate receipt.
                if candidateInString { return (index, nil, true) }
                var next = index
                while next < data.endIndex, isWhitespace(data[next]) {
                    next = data.index(after: next)
                }
                if depth == 1, arrayDepth == 0,
                   next < data.endIndex, data[next] == 0x7B, lastSignificantByte != 0x3A {
                    return (index, nil, true)
                }
                index = next
                if index >= data.endIndex { return (index, nil, true) }
                continue
            }
            if awaitingFirstMember {
                if isWhitespace(byte) {
                    index = data.index(after: index)
                    continue
                }
                if byte == 0x22 {
                    awaitingFirstMember = false
                    candidateInString = true
                    index = data.index(after: index)
                    continue
                }
                if byte == 0x7D {
                    let end = data.index(after: index)
                    let candidate = data.subdata(in: start..<end)
                    let node = (try? JSONSerialization.jsonObject(with: candidate)).map(JSONNode.init)
                    return (end, node, true)
                }
                return (data.index(after: start), nil, false)
            }
            if candidateInString {
                if candidateEscaped { candidateEscaped = false }
                else if byte == 0x5C { candidateEscaped = true }
                else if byte == 0x22 {
                    candidateInString = false
                    lastSignificantByte = byte
                }
            } else if byte == 0x22 {
                guard lastSignificantByte == 0x7B || lastSignificantByte == 0x2C || lastSignificantByte == 0x3A || lastSignificantByte == 0x5B else {
                    return (data.index(after: index), nil, false)
                }
                candidateInString = true
            } else if byte == 0x5B {
                arrayDepth += 1
                lastSignificantByte = byte
            } else if byte == 0x5D {
                arrayDepth = max(0, arrayDepth - 1)
                lastSignificantByte = byte
            } else if byte == 0x7B {
                if depth == 1, arrayDepth == 0, lastSignificantByte != 0x3A {
                    return (data.index(after: start), nil, false)
                }
                depth += 1
                lastSignificantByte = byte
            } else if byte == 0x7D, depth > 0 {
                depth -= 1
                if depth == 0 {
                    let end = data.index(after: index)
                    let candidate = data.subdata(in: start..<end)
                    let node = (try? JSONSerialization.jsonObject(with: candidate)).map(JSONNode.init)
                    return (end, node, true)
                }
                lastSignificantByte = byte
            } else if !isWhitespace(byte) {
                lastSignificantByte = byte
            }
            index = data.index(after: index)
        }
        return (data.endIndex, nil, true)
    }

    // A malformed brace inside a quoted diagnostic can contain nested
    // braces. Skip that complete span so its inner objects cannot become
    // recovery candidates. A quote closes the log text unless it appears
    // where a JSON key or value string can begin.
    private func skipMalformedQuotedBrace(at start: Data.Index) -> (end: Data.Index, quoteClosed: Bool) {
        var depth = 1
        var inNestedString = false
        var nestedEscaped = false
        var logEscaped = false
        var lastSignificantByte: UInt8 = 0x7B
        var index = data.index(after: start)
        while index < data.endIndex {
            let byte = data[index]
            if byte == 0x0A || byte == 0x0D { return (index, false) }
            if inNestedString {
                if nestedEscaped { nestedEscaped = false }
                else if byte == 0x5C { nestedEscaped = true }
                else if byte == 0x22 {
                    inNestedString = false
                    lastSignificantByte = byte
                }
                index = data.index(after: index)
                continue
            }
            if logEscaped {
                logEscaped = false
                if byte == 0x22 || byte == 0x5C {
                    lastSignificantByte = byte
                    index = data.index(after: index)
                    continue
                }
            }
            if byte == 0x5C {
                logEscaped = true
                index = data.index(after: index)
                continue
            }
            if byte == 0x22 {
                if lastSignificantByte == 0x7B || lastSignificantByte == 0x2C || lastSignificantByte == 0x3A || lastSignificantByte == 0x5B {
                    inNestedString = true
                    nestedEscaped = false
                    lastSignificantByte = byte
                } else {
                    return (data.index(after: index), true)
                }
            } else if byte == 0x7B {
                depth += 1
                lastSignificantByte = byte
            } else if byte == 0x7D {
                depth -= 1
                lastSignificantByte = byte
                if depth == 0 { return (data.index(after: index), false) }
            } else if !isWhitespace(byte) {
                lastSignificantByte = byte
            }
            index = data.index(after: index)
        }
        return (data.endIndex, false)
    }
}
