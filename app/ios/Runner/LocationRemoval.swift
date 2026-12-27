import AVFoundation
import Compression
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

  private static func removeFromImage(_ source: CGImageSource, _ type: String, at url: URL) throws {
    let original = try Data(contentsOf: url, options: .mappedIfSafe)
    let copy = hasLocation(source) ? try copyWithoutLocation(source, original, type) : nil
    let stripped = try withoutHiddenLocation(copy ?? original, type)
    guard let result = stripped ?? copy else { return }
    guard let written = CGImageSourceCreateWithData(result as CFData, nil), !hasLocation(written)
    else { throw Failure.locationKept }
    try result.write(to: url, options: .atomic)
  }

  private static func copyWithoutLocation(
    _ source: CGImageSource, _ original: Data, _ type: String
  ) throws -> Data {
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
    if type == UTType.png.identifier {
      // Image I/O would write one cut short again as if it were whole.
      try PngMetadata.requireWhole(original)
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
    return data as Data
  }

  /// Without the location Image I/O does not show, or copies along, in a JPEG's segments and a
  /// PNG's chunks. Nil where there is none.
  private static func withoutHiddenLocation(_ picture: Data, _ type: String) throws -> Data? {
    let stripped: Data?
    // Told by its first bytes: Image I/O can take a JPEG with an index of further images for a
    // HEIC.
    if picture.starts(with: [0xFF, 0xD8]) {
      stripped = try JpegMetadata.withoutLocation(picture)
    } else if type == UTType.png.identifier {
      stripped = try PngMetadata.withoutLocation(picture)
    } else {
      stripped = nil
    }
    if let stripped {
      guard let kept = orientation(picture), orientation(stripped) == kept else {
        throw Failure.locationKept
      }
    }
    return stripped
  }

  /// Nil where Image I/O shows nothing of the picture, such as one with a broken HDR gain map.
  private static func orientation(_ picture: Data) -> Int? {
    let source = CGImageSourceCreateWithData(picture as CFData, nil)
    let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) }
    guard let properties = properties as? [CFString: Any], !properties.isEmpty else { return nil }
    return properties[kCGImagePropertyOrientation] as? Int ?? 1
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
  fileprivate static func namesLocation(_ name: String) -> Bool {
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
    // Without its declaration the XML has no other encoding, such as UTF-7, to hide a "<" in.
    let bytes = Data(
      String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
        .replacingOccurrences(of: "<?xml", with: "<?_xml").utf8)
    // XMP has no document type, and one's declarations can crash the parser or keep it busy for
    // days: one that has any counts as a location.
    if bytes.range(of: Data("<!DOCTYPE".utf8)) != nil { return true }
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

/// The Exif and XMP segments ahead of a JPEG's scan. Of several Exif segments Image I/O shows one,
/// and it copies those behind the first table as they are.
private enum JpegMetadata {
  private static let extendedXMP = Data("http://ns.adobe.com/xmp/extension/\0".utf8)
  private static let guidSize = 32
  private static let extendedHeaderSize = extendedXMP.count + guidSize + 8
  private static let maxSegments = 10_000

  /// Zeroes a segment instead of cutting it out, as an index of further images (MPF) counts the
  /// bytes up to them.
  static func withoutLocation(_ jpeg: Data) throws -> Data? {
    let segments = try app1Segments(jpeg)
    let located =
      try segments.filter { try holdsLocation(jpeg[$0]) } + locatedExtendedXMP(jpeg, segments)
    guard !located.isEmpty else { return nil }
    var copy = jpeg
    for segment in located { copy.resetBytes(in: segment) }
    return copy
  }

  private static func holdsLocation(_ segment: Data) throws -> Bool {
    if segment.starts(with: ExifTiff.identifier) { return try ExifTiff.holdsLocation(segment) }
    return try segment.starts(with: XmpPacket.identifier) && XmpPacket.holdsLocation(segment)
  }

  /// A packet too long for one segment: each of its segments has the packet's GUID and length and
  /// its own offset in the packet, in any order. One that is not whole goes too: no reader can use
  /// what ImageMagick leaves of it, the last segment.
  private static func locatedExtendedXMP(_ jpeg: Data, _ segments: [Range<Int>]) throws
    -> [Range<Int>]
  {
    let parts = segments.filter { jpeg[$0].starts(with: extendedXMP) }
    let packets = Dictionary(grouping: parts) {
      jpeg[$0].dropFirst(extendedXMP.count).prefix(guidSize)
    }
    return try packets.values.filter { parts in
      try joined(parts.map { jpeg[$0] }).map(XmpPacket.holdsLocation) ?? true
    }.flatMap { $0 }
  }

  private static func joined(_ parts: [Data]) -> Data? {
    guard parts.allSatisfy({ $0.count >= extendedHeaderSize }) else { return nil }
    let numbered = parts.map { part in
      let numbers = part.prefix(extendedHeaderSize).suffix(8)
      return (
        length: number(numbers.prefix(4)), offset: number(numbers.suffix(4)),
        text: part.dropFirst(extendedHeaderSize)
      )
    }
    var packet = Data()
    for part in numbered.sorted(by: { $0.offset < $1.offset }) {
      guard part.offset == packet.count else { return nil }
      packet.append(part.text)
    }
    return numbered.allSatisfy { $0.length == packet.count } ? packet : nil
  }

  /// The payloads up to the scan. Stray bytes or a length that does not fit leave open what
  /// follows them.
  private static func app1Segments(_ jpeg: Data) throws -> [Range<Int>] {
    var segments: [Range<Int>] = []
    var offset = 2
    while let marker = jpeg[offset...].firstIndex(where: { $0 != 0xFF }) {
      guard marker > offset, jpeg[marker] != 0 else { throw LocationRemoval.Failure.locationKept }
      switch jpeg[marker] {
      case 0xDA, 0xD9:
        return segments
      case 0x01, 0xD0...0xD8:
        offset = marker + 1
      case let type:
        let start = marker + 3
        guard start <= jpeg.count else { return segments }
        let length = number(jpeg[marker + 1..<start])
        guard length >= 2, length - 2 <= jpeg.count - start else {
          throw LocationRemoval.Failure.locationKept
        }
        offset = start + length - 2
        if type == 0xE1 { segments.append(start..<offset) }
        guard segments.count <= maxSegments else { throw LocationRemoval.Failure.locationKept }
      }
    }
    return segments
  }

  private static func number(_ bytes: Data) -> Int {
    bytes.reduce(0) { $0 << 8 | Int($1) }
  }
}

/// A PNG's chunks that hold a location: Exif, XMP, and text named after a GPS tag or holding a
/// whole profile, as ImageMagick writes them. They go whole; the other chunks keep their bytes and
/// checksums.
private struct PngMetadata {
  private static let maxInflatedBytes = 8 << 20

  private var bytesLeftToInflate = maxInflatedBytes

  static func withoutLocation(_ png: Data) throws -> Data? {
    var metadata = PngMetadata()
    var lastKept = 0
    var stripped: Data?
    try forEachChunk(png) { type, chunk in
      guard try metadata.holdsLocation(type, png[chunk].dropFirst(8).dropLast(4)) else { return }
      if stripped == nil { stripped = Data() }
      stripped?.append(png[lastKept..<chunk.lowerBound])
      lastKept = chunk.upperBound
    }
    stripped?.append(png[lastKept...])
    return stripped
  }

  static func requireWhole(_ png: Data) throws {
    try forEachChunk(png) { _, _ in }
  }

  private static func forEachChunk(_ png: Data, _ visit: (String, Range<Int>) throws -> Void) throws
  {
    var offset = 8
    while png.count - offset >= 12 {
      let length = (offset..<(offset + 4)).reduce(0) { $0 * 256 + Int(png[$1]) }
      guard length <= png.count - offset - 12 else { throw LocationRemoval.Failure.unreadable }
      let end = offset + 12 + length
      let type = String(decoding: png[(offset + 4)..<(offset + 8)], as: UTF8.self)
      if type == "IEND" { return }
      try visit(type, offset..<end)
      offset = end
    }
    throw LocationRemoval.Failure.unreadable
  }

  private mutating func holdsLocation(_ type: String, _ data: Data) throws -> Bool {
    switch type {
    case "eXIf":
      return try ExifTiff.holdsLocation(data)
    case "tEXt", "zTXt", "iTXt":
      return try textHoldsLocation(type, data)
    default:
      return false
    }
  }

  private mutating func textHoldsLocation(_ type: String, _ data: Data) throws -> Bool {
    guard let terminator = data.prefix(80).firstIndex(of: 0), terminator > data.startIndex,
      let keyword = String(data: data[..<terminator], encoding: .isoLatin1)
    else { throw LocationRemoval.Failure.unreadable }
    if let name = keyword.split(separator: ":").last, LocationRemoval.namesLocation(String(name)) {
      return true
    }
    let value = data[(terminator + 1)...]
    switch keyword.lowercased() {
    case "xml:com.adobe.xmp":
      return try XmpPacket.holdsLocation(text(type, value))
    case "raw profile type exif":
      return try ExifTiff.holdsLocation(Self.profile(text(type, value)))
    case "raw profile type app1", "raw profile type xmp":
      let profile = try Self.profile(text(type, value))
      return profile.starts(with: ExifTiff.identifier)
        ? try ExifTiff.holdsLocation(profile) : try XmpPacket.holdsLocation(profile)
    default:
      return false
    }
  }

  /// The text starts after zTXt's method, or after iTXt's compression flag, method, language and
  /// translated keyword.
  private mutating func text(_ type: String, _ value: Data) throws -> Data {
    switch type {
    case "zTXt":
      return try inflated(value, method: value.first)
    case "iTXt":
      guard let language = value.dropFirst(2).firstIndex(of: 0),
        let keyword = value[(language + 1)...].firstIndex(of: 0)
      else { throw LocationRemoval.Failure.locationKept }
      let text = value[keyword...]
      return value.first == 0
        ? text.dropFirst() : try inflated(text, method: value.dropFirst().first)
    default:
      return value
    }
  }

  /// The deflated data starts after one byte and zlib's header of two, which Compression does not
  /// read.
  private mutating func inflated(_ value: Data, method: UInt8?) throws -> Data {
    var deflated = value.dropFirst(3)
    var text = Data()
    do {
      guard method == 0 else { throw LocationRemoval.Failure.locationKept }
      let filter = try InputFilter(.decompress, using: .zlib) { count -> Data? in
        defer { deflated = deflated.dropFirst(count) }
        return deflated.isEmpty ? nil : deflated.prefix(count)
      }
      while let block = try filter.readData(ofLength: 1 << 16), !block.isEmpty {
        bytesLeftToInflate -= block.count
        guard bytesLeftToInflate >= 0 else { throw LocationRemoval.Failure.locationKept }
        text.append(block)
      }
    } catch {
      throw LocationRemoval.Failure.locationKept
    }
    return text
  }

  /// A line each for the profile's name and its length, then its bytes in hexadecimal.
  private static func profile(_ text: Data) throws -> Data {
    let lines = text.split(separator: UInt8(ascii: "\n"), maxSplits: 2)
    guard lines.count == 3 else { throw LocationRemoval.Failure.locationKept }
    var profile = Data()
    var high: UInt8?
    for character in lines[2] where !isSpace(character) {
      guard let digit = Character(UnicodeScalar(character)).hexDigitValue.map(UInt8.init) else {
        throw LocationRemoval.Failure.locationKept
      }
      if let first = high { profile.append(first << 4 | digit) }
      high = high == nil ? digit : nil
    }
    return profile
  }

  private static func isSpace(_ character: UInt8) -> Bool {
    [UInt8(ascii: " "), UInt8(ascii: "\n"), UInt8(ascii: "\r")].contains(character)
  }
}

private enum XmpPacket {
  /// A NUL ends it, for which Image I/O takes any byte.
  static let identifier = Data("http://ns.adobe.com/xap/1.0/".utf8)
  private static let maxBytes = 8 << 20
  private static let maxAttributes = 5_000

  static func holdsLocation(_ packet: Data) throws -> Bool {
    let xml = packet.drop { $0 != UInt8(ascii: "<") }
    guard xml.count <= maxBytes, !hasTooManyAttributes(xml) else {
      throw LocationRemoval.Failure.locationKept
    }
    return LocationRemoval.isLocation(inXML: xml)
  }

  /// XMLParser compares each attribute of an element with all the others.
  private static func hasTooManyAttributes(_ xml: Data) -> Bool {
    var attributes = 0
    return xml.contains { byte in
      attributes = byte == UInt8(ascii: "<") ? 0 : attributes + (byte == UInt8(ascii: "=") ? 1 : 0)
      return attributes > maxAttributes
    }
  }
}

/// The TIFF structure of Exif: directories of 12-byte entries, each with a tag, a type, a count and
/// a value or its offset. What is read is counted against the structure's size, as crafted
/// directories can overlap.
private struct ExifTiff {
  static let identifier = Data("Exif\0".utf8)
  private static let xmpTag = 0x02BC
  private static let gpsDirectoryTag = 0x8825
  private static let gpsTags = 1...0x1F
  private static let typeSizes = [1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4]

  private struct Entry {
    let tag: Int
    let type: Int
    let count: Int
    let valueOffset: Int
  }

  private let tiff: Data
  private let isLittleEndian: Bool
  private var bytesLeft: Int

  /// With or without the identifier of a JPEG's segment, whose NUL a pad byte follows.
  static func holdsLocation(_ exif: Data) throws -> Bool {
    let tiff = exif.starts(with: identifier) ? exif.dropFirst(identifier.count + 1) : exif
    guard tiff.contains(where: { $0 != 0 }) else { return false }
    var structure = try ExifTiff(Data(tiff))
    return try structure.holdsLocation()
  }

  private init(_ tiff: Data) throws {
    let header = tiff.prefix(4)
    isLittleEndian = header == Data("II*\0".utf8)
    guard isLittleEndian || header == Data("MM\0*".utf8) else {
      throw LocationRemoval.Failure.locationKept
    }
    self.tiff = tiff
    bytesLeft = 2 * tiff.count
  }

  private mutating func holdsLocation() throws -> Bool {
    let first = try number(at: 4, size: 4)
    var seen: Set<Int> = []
    var directory = first
    // Some cameras leave nonsense for the offset of a directory after the first.
    while directory != 0, seen.insert(directory).inserted, directory == first || isWhole(directory)
    {
      for entry in try entries(of: directory) {
        switch entry.tag {
        case Self.gpsDirectoryTag:
          let gps = try number(at: entry.valueOffset, size: entry.type == 3 ? 2 : 4)
          if gps != 0, try gpsHoldsLocation(gps) { return true }
        case Self.xmpTag:
          if try XmpPacket.holdsLocation(value(of: entry)) { return true }
        default:
          break
        }
      }
      directory = (try? number(at: end(of: directory), size: 4)) ?? 0
    }
    return false
  }

  /// The version alone is no location, nor are values zeroed by another app.
  private mutating func gpsHoldsLocation(_ directory: Int) throws -> Bool {
    for entry in try entries(of: directory) where Self.gpsTags.contains(entry.tag) {
      if try value(of: entry).contains(where: { $0 != 0 }) { return true }
    }
    return false
  }

  private func end(of directory: Int) throws -> Int {
    try directory + 2 + 12 * number(at: directory, size: 2)
  }

  private func isWhole(_ directory: Int) -> Bool {
    (try? end(of: directory)).map { $0 <= tiff.count } ?? false
  }

  private mutating func entries(of directory: Int) throws -> [Entry] {
    guard isWhole(directory) else { throw LocationRemoval.Failure.locationKept }
    let end = try end(of: directory)
    try spend(end - directory)
    return try stride(from: directory + 2, through: end - 12, by: 12).map { offset in
      try Entry(
        tag: number(at: offset, size: 2), type: number(at: offset + 2, size: 2),
        count: number(at: offset + 4, size: 4), valueOffset: offset + 8)
    }
  }

  private mutating func value(of entry: Entry) throws -> Data {
    guard Self.typeSizes.indices.contains(entry.type - 1) else {
      throw LocationRemoval.Failure.locationKept
    }
    let size = entry.count * Self.typeSizes[entry.type - 1]
    let start = size <= 4 ? entry.valueOffset : try number(at: entry.valueOffset, size: 4)
    try spend(size)
    return try bytes(at: start, size: size)
  }

  private mutating func spend(_ size: Int) throws {
    bytesLeft -= size
    guard bytesLeft >= 0 else { throw LocationRemoval.Failure.locationKept }
  }

  private func number(at offset: Int, size: Int) throws -> Int {
    let bytes = try bytes(at: offset, size: size)
    return (isLittleEndian ? Data(bytes.reversed()) : bytes).reduce(0) { $0 << 8 | Int($1) }
  }

  private func bytes(at offset: Int, size: Int) throws -> Data {
    guard size <= tiff.count - offset else { throw LocationRemoval.Failure.locationKept }
    return tiff[offset..<offset + size]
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
