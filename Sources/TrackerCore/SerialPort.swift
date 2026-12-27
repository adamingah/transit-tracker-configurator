import Darwin
import Foundation

/// A USB serial port, opened so that connecting and disconnecting never resets the tracker.
final class SerialPort: @unchecked Sendable {
    private let fd: Int32

    static func candidates() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []).filter { $0.hasPrefix("cu.usbmodem") }.sorted().map { "/dev/" + $0 }
    }

    init(path: String) throws {
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw errno == EBUSY ? USBError.busy : USBError.unplugged }
        guard ioctl(fd, TIOCEXCL) == 0 else { close(fd); throw USBError.busy }
        var t = termios()
        tcgetattr(fd, &t)
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(HUPCL)   // dropping the control lines on close would restart the board
        cfsetspeed(&t, speed_t(B115200))
        tcsetattr(fd, TCSANOW, &t)
    }
    deinit { close(fd) }

    func write(_ data: Data) throws {
        var rest = data[...]
        let deadline = Date().addingTimeInterval(3)
        while !rest.isEmpty {
            let n = rest.prefix(64).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n > 0 { rest = rest.dropFirst(n) }
            else if errno == EAGAIN, Date() < deadline { usleep(2000) }
            else { throw USBError.unplugged }
        }
    }

    /// Whatever arrives within the wait, or nothing.
    func read(waitMilliseconds: Int32) throws -> Data {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, waitMilliseconds) > 0 else { return Data() }
        guard p.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0 else { throw USBError.unplugged }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n > 0 { return Data(buffer[0..<n]) }
        if n < 0, errno == EAGAIN { return Data() }
        throw USBError.unplugged
    }
}

public enum USBError: LocalizedError {
    case unplugged, busy, silent, wifiFailed
    public var errorDescription: String? {
        switch self {
        case .unplugged: "The USB connection was lost. Check the cable, then try again."
        case .busy: "Another app is using the tracker's USB connection. Close it, then try again."
        case .silent: "The USB device didn't answer like a Transit Tracker. Check that the cable carries data, not just power."
        case .wifiFailed: "The tracker couldn't join that network. Check the password, or restart the tracker to go back to its old network. The Matrix Portal only works with 2.4 GHz Wi-Fi."
        }
    }
}
