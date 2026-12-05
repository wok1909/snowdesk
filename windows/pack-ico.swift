// PNG 여러 장을 Windows .ico 하나로 묶는다 (Vista 이후 .ico는 PNG를 그대로 담을 수 있다).
// 사용법: swift windows/pack-ico.swift <출력.ico> <png> [<png> ...]   (각 PNG는 정사각형, 256px 이하)
import AppKit

let args = CommandLine.arguments
let images = args.dropFirst(2).map { path -> (Int, Data) in
    let data = try! Data(contentsOf: URL(fileURLWithPath: path))
    let rep = NSBitmapImageRep(data: data)!
    return (rep.pixelsWide, data)
}

var out = Data()
func put16(_ v: Int) { out.append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)]) }
func put32(_ v: Int) { put16(v & 0xffff); put16(v >> 16) }

put16(0); put16(1); put16(images.count)
var offset = 6 + 16 * images.count
for (size, data) in images {
    out.append(UInt8(size >= 256 ? 0 : size))
    out.append(UInt8(size >= 256 ? 0 : size))
    out.append(0); out.append(0)
    put16(1); put16(32)
    put32(data.count); put32(offset)
    offset += data.count
}
for (_, data) in images { out.append(data) }
try! out.write(to: URL(fileURLWithPath: args[1]))
