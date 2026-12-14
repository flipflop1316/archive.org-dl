import Foundation

struct ImageDimensions: Equatable {
    let width: Int
    let height: Int
}

enum ImageProbe {
    private static let limiter = RequestLimiter(limit: 2)

    static func dimensions(urlString: String, maxBytes: Int = 262144, timeout: TimeInterval = 10) async -> ImageDimensions? {
        await limiter.acquire()
        if Task.isCancelled {
            await limiter.release()
            return nil
        }
        let result = await fetchDimensions(urlString: urlString, maxBytes: maxBytes, timeout: timeout)
        await limiter.release()
        return result
    }

    private static func fetchDimensions(urlString: String, maxBytes: Int, timeout: TimeInterval) async -> ImageDimensions? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-\(maxBytes - 1)", forHTTPHeaderField: "Range")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
                return nil
            }
            return parseDimensions(data)
        } catch {
            return nil
        }
    }

    static func parseDimensions(_ data: Data) -> ImageDimensions? {
        let bytes = [UInt8](data.prefix(300_000))
        guard bytes.count >= 10 else { return nil }

        // PNG: signature + IHDR width/height at offsets 16..23 (big endian)
        if bytes.count >= 24 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 &&
            bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A {
            let width = Int(bytes[16]) << 24 | Int(bytes[17]) << 16 | Int(bytes[18]) << 8 | Int(bytes[19])
            let height = Int(bytes[20]) << 24 | Int(bytes[21]) << 16 | Int(bytes[22]) << 8 | Int(bytes[23])
            return valid(width, height)
        }

        // GIF87a / GIF89a: little-endian width/height at offsets 6..9
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 &&
            (bytes[4] == 0x37 || bytes[4] == 0x39) && bytes[5] == 0x61 {
            let width = Int(bytes[6]) | Int(bytes[7]) << 8
            let height = Int(bytes[8]) | Int(bytes[9]) << 8
            return valid(width, height)
        }

        // JPEG: scan markers for a Start Of Frame segment
        if bytes[0] == 0xFF && bytes[1] == 0xD8 {
            return parseJPEG(bytes)
        }

        // WebP: RIFF .... WEBP
        if bytes.count >= 30 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
            bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return parseWebP(bytes)
        }

        // BMP: "BM", DIB header width/height (signed 32-bit little endian)
        if bytes[0] == 0x42 && bytes[1] == 0x4D && bytes.count >= 26 {
            let width = Int(Int32(bitPattern: UInt32(bytes[18]) | UInt32(bytes[19]) << 8 | UInt32(bytes[20]) << 16 | UInt32(bytes[21]) << 24))
            let rawHeight = Int(Int32(bitPattern: UInt32(bytes[22]) | UInt32(bytes[23]) << 8 | UInt32(bytes[24]) << 16 | UInt32(bytes[25]) << 24))
            return valid(width, abs(rawHeight))
        }

        return nil
    }

    private static func valid(_ width: Int, _ height: Int) -> ImageDimensions? {
        guard width > 0, height > 0 else { return nil }
        return ImageDimensions(width: width, height: height)
    }

    private static func parseJPEG(_ bytes: [UInt8]) -> ImageDimensions? {
        var i = 2
        while i + 9 < bytes.count {
            guard bytes[i] == 0xFF else {
                i += 1
                continue
            }
            while i < bytes.count && bytes[i] == 0xFF { i += 1 }
            guard i < bytes.count else { break }
            let marker = bytes[i]
            i += 1
            if marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { continue }
            if marker == 0xD9 || marker == 0xDA { break }
            guard i + 1 < bytes.count else { break }
            let segmentLength = Int(bytes[i]) << 8 | Int(bytes[i + 1])
            guard segmentLength >= 2 else { break }
            let isSOF = (marker >= 0xC0 && marker <= 0xC3) || (marker >= 0xC5 && marker <= 0xC7) ||
                        (marker >= 0xC9 && marker <= 0xCB) || (marker >= 0xCD && marker <= 0xCF)
            if isSOF {
                guard i + 6 < bytes.count else { break }
                let height = Int(bytes[i + 3]) << 8 | Int(bytes[i + 4])
                let width = Int(bytes[i + 5]) << 8 | Int(bytes[i + 6])
                return valid(width, height)
            }
            i += segmentLength
        }
        return nil
    }

    private static func parseWebP(_ bytes: [UInt8]) -> ImageDimensions? {
        let kind = String(bytes: bytes[12..<16], encoding: .ascii)
        switch kind {
        case "VP8 ":
            guard bytes.count >= 30, bytes[23] == 0x9D, bytes[24] == 0x01, bytes[25] == 0x2A else { return nil }
            let width = (Int(bytes[26]) | Int(bytes[27]) << 8) & 0x3FFF
            let height = (Int(bytes[28]) | Int(bytes[29]) << 8) & 0x3FFF
            return valid(width, height)
        case "VP8L":
            guard bytes.count >= 25, bytes[20] == 0x2F else { return nil }
            let bits = UInt32(bytes[21]) | UInt32(bytes[22]) << 8 | UInt32(bytes[23]) << 16 | UInt32(bytes[24]) << 24
            let width = Int(bits & 0x3FFF) + 1
            let height = Int((bits >> 14) & 0x3FFF) + 1
            return valid(width, height)
        case "VP8X":
            guard bytes.count >= 30 else { return nil }
            let width = (Int(bytes[24]) | Int(bytes[25]) << 8 | Int(bytes[26]) << 16) + 1
            let height = (Int(bytes[27]) | Int(bytes[28]) << 8 | Int(bytes[29]) << 16) + 1
            return valid(width, height)
        default:
            return nil
        }
    }
}
