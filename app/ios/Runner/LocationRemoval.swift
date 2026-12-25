import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Takes the location out of a picked photo or video in place, as `LocationRemoval.kt` does on
/// Android, without encoding a JPEG, HEIC or video again. A file without a location stays
/// untouched.
enum LocationRemoval {
  enum Failure: Error {
    case unreadable
    case notCopied
    case locationKept
  }

  static func remove(from url: URL, picturesOnly: Bool = false) throws {
    let type = UTType(filenameExtension: url.pathExtension)
    if type?.conforms(to: .movie) == true {
      if !picturesOnly { try VideoLocation.remove(from: url) }
    } else if let (picture, content) = picture(at: url) {
      try removeFromImage(picture, content, at: url)
    } else if let type, isPhoto(type) {
      throw Failure.unreadable
    }
  }

  /// Told by the content first: iOS does not know every picture's extension (a JPEG's `.jfif`),
  /// and Image I/O trusts one so far that it finds no image in a JPEG named `.mpo`.
  private static func picture(at url: URL) -> (CGImageSource, String)? {
    let data = try? Data(contentsOf: url, options: .mappedIfSafe)
    let sources = [
      data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) },
      CGImageSourceCreateWithURL(url as CFURL, nil),
    ]
    for case let source? in sources {
      // Image I/O names types iOS does not know, such as an animated AVIF's `public.avis`.
      if let type = CGImageSourceGetType(source) as String?,
        UTType(type)?.conforms(to: .image) != false, CGImageSourceGetCount(source) > 0
      {
        return (source, type)
      }
    }
    return nil
  }

  /// Whether a file of this type should open as a picture. Image I/O never reads some, such as
  /// SVG.
  private static func isPhoto(_ type: UTType) -> Bool {
    type.conforms(to: .rawImage)
      || (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).contains(type.identifier)
  }

  private static func removeFromImage(_ original: CGImageSource, _ type: String, at url: URL) throws
  {
    let isPng = type == UTType.png.identifier
    let stripped =
      isPng ? try pngWithoutLocationText(Data(contentsOf: url, options: .mappedIfSafe)) : nil
    let source: CGImageSource
    if let stripped {
      guard let copy = CGImageSourceCreateWithData(stripped as CFData, nil) else {
        throw Failure.notCopied
      }
      source = copy
    } else {
      source = original
    }
    guard hasLocation(source) else {
      if let stripped { try stripped.write(to: url, options: .atomic) }
      return
    }
    // Image I/O would leave the coordinates in the bytes of a TIFF or a Photoshop file, and takes
    // a raw photo of a camera it does not know for a TIFF, whose other parts it would drop.
    guard type != UTType.tiff.identifier, type != "com.adobe.photoshop-image" else {
      throw Failure.notCopied
    }
    let count = CGImageSourceGetCount(source)
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, type as CFString, count, nil)
    else {
      throw Failure.notCopied
    }
    if isPng {
      // Image I/O's lossless copy keeps a PNG's location, and PNG loses nothing when written again.
      // The properties carry what the XMP does not: text chunks, DPI, orientation, an APNG's loop
      // count and frame delays.
      CGImageDestinationSetProperties(
        destination, withoutGPS(CGImageSourceCopyProperties(source, nil)) as CFDictionary)
      for index in 0..<count {
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
          throw Failure.notCopied
        }
        var properties = withoutGPS(CGImageSourceCopyPropertiesAtIndex(source, index, nil))
        properties[kCGImageMetadataShouldExcludeGPS] = true
        CGImageDestinationAddImageAndMetadata(
          destination, image,
          CGImageSourceCopyMetadataAtIndex(source, index, nil).map(withoutLocation),
          properties as CFDictionary)
      }
      guard CGImageDestinationFinalize(destination) else { throw Failure.notCopied }
    } else {
      // Without the metadata given, a JPEG's copy loses its orientation and a HEIC's keeps its
      // location.
      var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
      if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
        options[kCGImageDestinationMetadata] = withoutLocation(metadata)
      }
      var error: Unmanaged<CFError>?
      guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error)
      else { throw error?.takeRetainedValue() ?? Failure.notCopied }
    }
    guard let copy = CGImageSourceCreateWithData(data, nil), !hasLocation(copy) else {
      throw Failure.locationKept
    }
    if isPng, try pngWithoutLocationText(data as Data) != nil {
      throw Failure.locationKept
    }
    try data.write(to: url, options: .atomic)
  }

  /// Image I/O does not expose arbitrary PNG text keywords. Remove the entire named chunk,
  /// compressed or not; the other chunks keep their bytes and checksums.
  private static func pngWithoutLocationText(_ data: Data) throws -> Data? {
    var offset = 8
    var lastKept = 0
    var stripped: Data?
    while data.count - offset >= 12 {
      let length = (offset..<(offset + 4)).reduce(0) { $0 * 256 + Int(data[$1]) }
      guard length <= data.count - offset - 12 else { throw Failure.unreadable }
      let start = offset + 8
      let end = start + length + 4
      let type = String(decoding: data[(offset + 4)..<start], as: UTF8.self)
      switch type {
      case "tEXt", "zTXt", "iTXt":
        let keywordBytes = data[start..<(start + min(length, 80))]
        guard let terminator = keywordBytes.firstIndex(of: 0), terminator > start,
          let keyword = String(data: data[start..<terminator], encoding: .isoLatin1)
        else { throw Failure.unreadable }
        if let name = keyword.split(separator: ":").last, namesLocation(String(name)) {
          if stripped == nil { stripped = Data() }
          stripped?.append(contentsOf: data[lastKept..<offset])
          lastKept = end
        }
      case "IEND":
        stripped?.append(contentsOf: data[lastKept...])
        return stripped
      default:
        break
      }
      offset = end
    }
    throw Failure.unreadable
  }

  /// Without {GPS} and without what Image I/O would write back into the XMP from the other
  /// dictionaries, such as IPTC's `LocationShown`.
  private static func withoutGPS(_ properties: CFDictionary?) -> [CFString: Any] {
    var properties = properties as? [CFString: Any] ?? [:]
    properties[kCGImagePropertyGPSDictionary] = nil
    for (key, value) in properties {
      guard var dictionary = value as? [String: Any] else { continue }
      dictionary = dictionary.filter { !namesLocation($0.key) && !holdsLocation($0.value) }
      properties[key] = dictionary
    }
    return properties
  }

  private static func holdsLocation(_ value: Any) -> Bool {
    if let dictionary = value as? [String: Any] {
      return dictionary.contains { namesLocation($0.key) || holdsLocation($0.value) }
    }
    if let array = value as? [Any] {
      return array.contains(where: holdsLocation)
    }
    return false
  }

  private static func hasLocation(_ source: CGImageSource) -> Bool {
    (0..<CGImageSourceGetCount(source)).contains { index in
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      let gps = properties?[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
      guard gps.keys.allSatisfy({ $0 == kCGImagePropertyGPSVersion }) else { return true }
      guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else {
        return false
      }
      return !locationTags(metadata).isEmpty
    }
  }

  private static func withoutLocation(_ metadata: CGImageMetadata) -> CGImageMetadata {
    guard let copy = CGImageMetadataCreateMutableCopy(metadata) else { return metadata }
    for path in locationTags(metadata) {
      CGImageMetadataRemoveTagWithPath(copy, nil, path as CFString)
    }
    return copy
  }

  /// The paths of the top-level tags that hold a position, in any namespace: the EXIF GPS tags
  /// in EXIF or XMP, a drone's (DJI's `drone-dji:GpsLatitude`) and structures such as IPTC's
  /// `Iptc4xmpExt:LocationShown`, which go whole, the place names in them included.
  private static func locationTags(_ metadata: CGImageMetadata) -> [String] {
    let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
    return tags.compactMap { tag in
      guard holdsLocation(tag), let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
        let name = CGImageMetadataTagCopyName(tag) as String?
      else { return nil }
      return "\(prefix):\(name)"
    }
  }

  private static func holdsLocation(_ tag: CGImageMetadataTag) -> Bool {
    if let name = CGImageMetadataTagCopyName(tag) as String?, namesLocation(name) { return true }
    return children(tag).contains(where: holdsLocation)
  }

  /// The names `XmpGps` in LocationRemoval.kt takes for a location's; the version and the GPS
  /// IFD's pointer hold none.
  private static func namesLocation(_ name: String) -> Bool {
    let lowercased = name.lowercased()
    guard lowercased != "gpsversionid", lowercased != "gpsinfo" else { return false }
    return lowercased.hasPrefix("gps")
      || ["latitude", "longitude", "altitude"].contains(where: lowercased.contains)
      || ["Lat", "Lon", "Lng"].contains(where: name.hasSuffix)
  }

  /// A structure's fields or an array's items.
  private static func children(_ tag: CGImageMetadataTag) -> [CGImageMetadataTag] {
    let value = CGImageMetadataTagCopyValue(tag)
    let items: [AnyObject]
    if let structure = value as? NSDictionary {
      items = structure.allValues as [AnyObject]
    } else if let array = value as? NSArray {
      items = array as [AnyObject]
    } else {
      return []
    }
    return items.compactMap { item in
      CFGetTypeID(item) == CGImageMetadataTagGetTypeID() ? (item as! CGImageMetadataTag) : nil
    }
  }

  /// Whether a video's XMP or other XML holds a position. Image I/O does not tell, as iOS 18
  /// reads no XMP packet with its usual header.
  static func isLocation(inXML data: Data) -> Bool {
    // Without its NUL bytes UTF-16 reads as UTF-8 as far as it is ASCII, which the names are.
    let bytes = data.filter { $0 != 0 }
    let names = XMLNames()
    let parser = XMLParser(data: bytes)
    parser.delegate = names
    let isRead = parser.parse()
    if names.nameLocation { return true }
    if isRead, names.areXMP { return false }
    // Other XML can name the location in a value, as Sony's `<Item name="Latitude" …/>` does.
    let text = String(decoding: bytes, as: UTF8.self).lowercased()
    return ["gps", "latitude", "longitude"].contains(where: text.contains)
  }

  private final class XMLNames: NSObject, XMLParserDelegate {
    private(set) var areXMP = false
    private(set) var nameLocation = false

    func parser(
      _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
      qualifiedName: String?, attributes: [String: String]
    ) {
      if element.hasSuffix(":RDF") { areXMP = true }
      let names = [element] + attributes.keys.filter { !$0.hasPrefix("xmlns:") }
      if names.contains(where: { namesLocation($0.components(separatedBy: ":").last ?? $0) }) {
        nameLocation = true
        parser.abortParsing()
      }
    }
  }
}

/// Finds the location in the boxes of an MP4, 3GP or QuickTime file, which AVFoundation reports
/// under names that differ by the kind of file or not at all, and takes it out where it is, as
/// `IsoLocation` in LocationRemoval.kt does: a location's box becomes a `free` box, XMP that
/// holds a location goes whole, and the values of Apple's location keys are zeroed. The tracks
/// and samples stay as they were.
enum VideoLocation {
  static func remove(from url: URL) throws {
    let patches = try BoxWalk(url).patches
    if !patches.isEmpty {
      try apply(patches, to: url)
      guard try BoxWalk(url).patches.isEmpty else { throw LocationRemoval.Failure.locationKept }
    }
    guard !reportsLocation(url) else { throw LocationRemoval.Failure.locationKept }
  }

  fileprivate struct Patch {
    let freedType: UInt64?
    let zeroed: Range<UInt64>
  }

  private static func apply(_ patches: [Patch], to url: URL) throws {
    let file = try FileHandle(forUpdating: url)
    defer { try? file.close() }
    for patch in patches {
      try file.seek(toOffset: patch.zeroed.lowerBound)
      var left = patch.zeroed.count
      while left > 0 {
        let count = min(left, 1 << 16)
        try file.write(contentsOf: Data(count: count))
        left -= count
      }
      if let offset = patch.freedType {
        try file.seek(toOffset: offset)
        try file.write(contentsOf: Data("free".utf8))
      }
    }
  }

  /// What AVFoundation still finds, for a place the boxes looked at do not cover, a timed metadata
  /// track among them.
  private static func reportsLocation(_ url: URL) -> Bool {
    let asset = AVURLAsset(url: url)
    let items = asset.metadata + asset.tracks.flatMap(\.metadata)
    if items.contains(where: { isLocation($0) && holdsValue($0) }) { return true }
    return asset.tracks(withMediaType: .metadata).contains { track in
      track.formatDescriptions.contains { description in
        let identifiers = CMMetadataFormatDescriptionGetIdentifiers(
          description as! CMMetadataFormatDescription)
        return (identifiers as? [String] ?? []).contains(
          kCMMetadataIdentifier_QuickTimeMetadataLocation_ISO6709 as String)
      }
    }
  }

  private static func isLocation(_ item: AVMetadataItem) -> Bool {
    item.commonKey == .commonKeyLocation
      || item.identifier.map { namesLocation($0.rawValue) } == true
  }

  private static func namesLocation(_ identifier: String) -> Bool {
    let lowercased = identifier.lowercased()
    return lowercased.contains("location") || lowercased.hasSuffix("/%a9xyz")
      || lowercased.hasSuffix("/loci")
  }

  private static func holdsValue(_ item: AVMetadataItem) -> Bool {
    if let number = item.numberValue { return number != 0 }
    if let text = item.stringValue {
      return !text.trimmingCharacters(in: .whitespaces.union(.controlCharacters)).isEmpty
    }
    return item.dataValue?.contains { $0 != 0 } ?? true
  }
}

/// The boxes of ISO BMFF and QuickTime: a 32-bit size and the type, then a 64-bit size where the
/// first is 1; a size of 0 runs to the end. A size that does not fit ends the list, and the boxes
/// and bytes read are counted against a bound.
private final class BoxWalk {
  private struct Box {
    let start: UInt64
    let type: String
    let payload: Range<UInt64>
  }

  private static let locationTypes: Set<String> = ["\u{A9}xyz", "loci", "gps ", "gps0"]
  private static let xmpID = Data([
    0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8, 0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC,
  ])
  private static let maxBoxes = 100_000
  private static let maxDepth = 8
  private static let maxBytes = 8 << 20

  private(set) var patches: [VideoLocation.Patch] = []
  private let file: FileHandle
  private var boxesRead = 0
  private var bytesRead = 0

  init(_ url: URL) throws {
    file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    try visitAll(0..<file.seekToEnd(), depth: 0)
  }

  private func visitAll(_ range: Range<UInt64>, depth: Int) throws {
    guard depth <= Self.maxDepth else { return }
    for box in try children(range) { try visit(box, depth: depth) }
  }

  private func visit(_ box: Box, depth: Int) throws {
    switch box.type {
    case let type where Self.locationTypes.contains(type):
      if try holdsData(box.payload) { free(box) }
    case "XMP_", "xml ":
      if LocationRemoval.isLocation(inXML: try read(box.payload)) { free(box) }
    case "uuid":
      let (id, xmp) = split(box.payload, at: Self.xmpID.count)
      if try read(id) == Self.xmpID, LocationRemoval.isLocation(inXML: try read(xmp)) { free(box) }
    case "moov", "trak", "udta":
      try visitAll(box.payload, depth: depth + 1)
    case "meta":
      try visitMeta(box, depth: depth + 1)
    default:
      break
    }
  }

  /// QuickTime's `meta` starts with its children, ISO's with a version and flags; either way the
  /// first child is `hdlr`.
  private func visitMeta(_ meta: Box, depth: Int) throws {
    guard depth <= Self.maxDepth else { return }
    let (first, _) = split(meta.payload, at: 8)
    let isQuickTime = try read(first).suffix(4) == Data("hdlr".utf8)
    let boxes = try children(isQuickTime ? meta.payload : split(meta.payload, at: 4).1)
    let locationKeys = try boxes.first { $0.type == "keys" }.map(locationKeys) ?? []
    for box in boxes {
      if box.type == "ilst" {
        try visitItems(box, locationKeys: locationKeys)
      } else {
        try visit(box, depth: depth)
      }
    }
  }

  /// An item of Apple's is named by its 1-based index into `keys`; its `data` boxes start with
  /// their type and locale.
  private func visitItems(_ list: Box, locationKeys: Set<UInt64>) throws {
    for item in try children(list.payload) {
      let values = try children(item.payload).filter { $0.type == "data" }
        .map { split($0.payload, at: 8).1 }.filter(holdsData)
      if Self.locationTypes.contains(item.type) {
        if !values.isEmpty { free(item) }
      } else if locationKeys.contains(Self.number(item.type.unicodeScalars.map { UInt8($0.value) }))
      {
        patches += values.map { VideoLocation.Patch(freedType: nil, zeroed: $0) }
      }
    }
  }

  /// After a version, flags and a count, each key: its size, namespace and name.
  private func locationKeys(_ keys: Box) throws -> Set<UInt64> {
    var found: Set<UInt64> = []
    var index: UInt64 = 1
    var entries = try read(split(keys.payload, at: 8).1)
    while entries.count >= 8 {
      let size = Int(Self.number(entries.prefix(4)))
      guard size >= 8, size <= entries.count else { break }
      let name = String(decoding: entries.prefix(size).dropFirst(8), as: UTF8.self)
      if name.lowercased().contains("location") { found.insert(index) }
      entries = entries.dropFirst(size)
      index += 1
    }
    return found
  }

  private func children(_ range: Range<UInt64>) throws -> [Box] {
    var boxes: [Box] = []
    var start = range.lowerBound
    while range.upperBound - start >= 8 {
      boxesRead += 1
      guard boxesRead <= Self.maxBoxes else { throw LocationRemoval.Failure.unreadable }
      let header = try read(start..<start + 8)
      var size = Self.number(header.prefix(4))
      var headerSize: UInt64 = 8
      if size == 1 {
        guard range.upperBound - start >= 16 else { break }
        size = Self.number(try read(start + 8..<start + 16))
        headerSize = 16
      } else if size == 0 {
        size = range.upperBound - start
      }
      guard size >= headerSize, size <= range.upperBound - start else { break }
      let type = String(String.UnicodeScalarView(header.suffix(4).map { Unicode.Scalar($0) }))
      boxes.append(Box(start: start, type: type, payload: start + headerSize..<start + size))
      start += size
    }
    return boxes
  }

  private func free(_ box: Box) {
    patches.append(VideoLocation.Patch(freedType: box.start + 4, zeroed: box.payload))
  }

  private func holdsData(_ range: Range<UInt64>) throws -> Bool {
    var rest = range
    while !rest.isEmpty {
      let (block, after) = split(rest, at: 1 << 16)
      if try autoreleasepool(invoking: { try read(block).contains { $0 != 0 } }) { return true }
      rest = after
    }
    return false
  }

  private func read(_ range: Range<UInt64>) throws -> Data {
    guard !range.isEmpty else { return Data() }
    guard range.count <= Self.maxBytes - bytesRead else {
      throw LocationRemoval.Failure.unreadable
    }
    bytesRead += range.count
    try file.seek(toOffset: range.lowerBound)
    guard let data = try file.read(upToCount: range.count), data.count == range.count else {
      throw LocationRemoval.Failure.unreadable
    }
    return data
  }

  private func split(_ range: Range<UInt64>, at count: Int) -> (Range<UInt64>, Range<UInt64>) {
    let middle = min(range.lowerBound + UInt64(count), range.upperBound)
    return (range.lowerBound..<middle, middle..<range.upperBound)
  }

  private static func number(_ bytes: some Sequence<UInt8>) -> UInt64 {
    bytes.reduce(0) { $0 << 8 | UInt64($1) }
  }
}
