import Foundation

/// Адреси, куди скрипт модуля не ходить, навіть якщо домен дозволений: домен автора модуля може вказувати
/// на роутер, localhost чи інший Mac у мережі, і відповіді «є / немає» вже кажуть, що там стоїть.
public enum PrivateAddress {
    /// Чи IP (v4 чи v6, рядком) — локальний, приватний, link-local, CGNAT, multicast чи зарезервований.
    public static func isPrivate(_ ip: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 {
            let b = withUnsafeBytes(of: v4.s_addr) { Array($0) }   // мережевий порядок
            return isPrivateV4(b)
        }
        if inet_pton(AF_INET6, ip, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            if b.allSatisfy({ $0 == 0 }) { return true }                                  // ::
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }            // ::1
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {      // ::ffff:a.b.c.d
                return isPrivateV4(Array(b[12..<16]))
            }
            if b[0] & 0xfe == 0xfc { return true }                                        // fc00::/7
            if b[0] == 0xfe && b[1] & 0xc0 == 0x80 { return true }                        // fe80::/10
            if b[0] == 0xff { return true }                                               // multicast
            if b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8 { return true } // документація
            return false
        }
        return true   // не IP — не пускаємо
    }

    static func isPrivateV4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return true }
        switch (b[0], b[1]) {
        case (0, _), (10, _), (127, _): return true
        case (100, 64...127): return true      // CGNAT
        case (169, 254): return true           // link-local
        case (172, 16...31): return true
        case (192, 168): return true
        case (192, 0) where b[2] == 0 || b[2] == 2: return true
        case (198, 18...19): return true
        case (198, 51) where b[2] == 100: return true
        case (203, 0) where b[2] == 113: return true
        default: return b[0] >= 224        // multicast і зарезервовані
        }
    }

    /// IP-адреси хоста (getaddrinfo). Порожньо — не розвʼязався.
    public static func resolve(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buf))
            }
            p = a.pointee.ai_next
        }
        return out
    }
}
