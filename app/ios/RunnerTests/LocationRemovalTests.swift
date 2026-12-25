import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class LocationRemovalTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: folder)
  }

  func testAJpegLosesItsLocationAndKeepsItsOrientationOtherTagsAndImageData() throws {
    let url = try photo(.jpeg, withLocation: true)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try hasLocation(url))

    XCTAssertNil(removeLocation(from: url))

    XCTAssertFalse(try hasLocation(url))
    let properties = try self.properties(url)
    XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
    XCTAssertEqual(
      (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake]
        as? String, "Camera")
    XCTAssertEqual(try pixels(url), pixelsBefore)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["photo.jpeg"])
  }

  func testAHeicLosesItsLocationAndKeepsItsImageData() throws {
    guard
      (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(UTType.heic.identifier)
    else { throw XCTSkip("Image I/O cannot write HEIC here") }
    let url = try photo(.heic, withLocation: true)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try hasLocation(url))

    XCTAssertNil(removeLocation(from: url))

    XCTAssertFalse(try hasLocation(url))
    XCTAssertEqual(
      (try properties(url)[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[
        kCGImagePropertyTIFFMake] as? String, "Camera")
    XCTAssertEqual(try pixels(url), pixelsBefore)
  }

  func testAPngLosesItsLocationAndKeepsItsPixels() throws {
    let url = try photo(.png, withLocation: true)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try hasLocation(url))

    XCTAssertNil(removeLocation(from: url))

    XCTAssertFalse(try hasLocation(url))
    XCTAssertEqual(try pixels(url), pixelsBefore)
    let properties = try self.properties(url)
    XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
    XCTAssertEqual(
      (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake]
        as? String, "Camera")
    XCTAssertEqual(
      (properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGTitle]
        as? String, "Garden")
    XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Int, 144)
  }

  func testAnAnimatedPngLosesItsLocationAndKeepsItsFramesTimingAndLoops() throws {
    let url = folder.appendingPathComponent("animated.png")
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 2, nil))
    CGImageDestinationSetProperties(
      destination,
      [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 3]] as CFDictionary)
    for (delay, gps) in [(0.25, Self.gps as Any?), (0.5, nil)] {
      var properties: [CFString: Any] = [
        kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]
      ]
      properties[kCGImagePropertyGPSDictionary] = gps
      CGImageDestinationAddImage(destination, try pattern(), properties as CFDictionary)
    }
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    XCTAssertTrue(try hasLocation(url))

    XCTAssertNil(removeLocation(from: url))

    XCTAssertFalse(try hasLocation(url))
    let source = try source(url)
    XCTAssertEqual(CGImageSourceGetCount(source), 2)
    let file = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
    XCTAssertEqual(
      (file?[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyAPNGLoopCount]
        as? Int, 3)
    let delays = (0..<2).map { index in
      let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      return (frame?[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[
        kCGImagePropertyAPNGDelayTime] as? Double
    }
    XCTAssertEqual(delays, [0.25, 0.5])
  }

  func testAGpsVersionAloneIsNoLocationAndTheFileIsNotWrittenTo() throws {
    let url = try photo(
      .png,
      xmp: """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/"
            exif:GPSVersionID="2.2.0.0"/>
         </rdf:RDF>
        </x:xmpmeta>
        """)
    XCTAssertTrue(try xmp(url).contains("GPSVersionID"))
    let before = try Data(contentsOf: url)
    let modified = try modificationDate(url)

    XCTAssertNil(removeLocation(from: url))

    XCTAssertEqual(try Data(contentsOf: url), before)
    XCTAssertEqual(try modificationDate(url), modified)
  }

  func testPngGpsTextChunksAreRemovedWithoutChangingOtherChunks() throws {
    let url = try photo(.png, withLocation: false)
    let original = Array(try Data(contentsOf: url))
    let safe = Self.pngChunk("tEXt", Array("Description\0A park".utf8))
    let text = Self.pngChunk("tEXt", Array("exif:GPSLatitude\0".utf8) + Array("52.5".utf8))
    let deflatedLongitude: [UInt8] = [120, 156, 51, 52, 214, 51, 1, 0, 1, 241, 0, 199]
    let compressed = Self.pngChunk(
      "zTXt", Array("exif:GPSLongitude\0".utf8) + [0] + deflatedLongitude)
    let international = Self.pngChunk(
      "iTXt", Array("GPSAltitude\0".utf8) + [0, 0, 0, 0] + Array("34.5".utf8))
    var bytes = original
    bytes.insert(contentsOf: text + safe + compressed + international, at: 33)
    try Data(bytes).write(to: url)

    XCTAssertNil(removeLocation(from: url))

    var expected = original
    expected.insert(contentsOf: safe, at: 33)
    XCTAssertEqual(try Data(contentsOf: url), Data(expected))
  }

  func testADronesPositionAndIptcLocationsInXmpLeaveAJpegAndTheRestStays() throws {
    let url = try photo(.jpeg, xmp: Self.droneXmp)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try xmp(url).contains("GpsLatitude"))

    XCTAssertNil(removeLocation(from: url))

    try assertNoPosition(in: xmp(url))
    XCTAssertTrue(try xmp(url).contains("GimbalYawDegree"))
    XCTAssertEqual(try pixels(url), pixelsBefore)
  }

  func testADronesPositionAndIptcLocationsInXmpLeaveAPng() throws {
    let url = try photo(.png, xmp: Self.droneXmp)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try xmp(url).contains("LocationShown"))

    XCTAssertNil(removeLocation(from: url))

    try assertNoPosition(in: xmp(url))
    XCTAssertTrue(try xmp(url).contains("GimbalYawDegree"))
    XCTAssertEqual(try pixels(url), pixelsBefore)
  }

  func testAPhotoWithoutLocationIsNotWrittenTo() throws {
    let url = try photo(.jpeg, withLocation: false)
    let before = try Data(contentsOf: url)
    let modified = try modificationDate(url)

    XCTAssertNil(removeLocation(from: url))

    XCTAssertEqual(try Data(contentsOf: url), before)
    XCTAssertEqual(try modificationDate(url), modified)
  }

  func testAFileThatIsNoPhotoOrVideoIsLeftAlone() throws {
    let url = folder.appendingPathComponent("notes.txt")
    try Data("52.5200 N, 13.4050 E".utf8).write(to: url)

    XCTAssertNil(removeLocation(from: url))

    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "52.5200 N, 13.4050 E")
  }

  func testAnUnreadablePhotoFailsAndStaysAsItWas() throws {
    let url = folder.appendingPathComponent("broken.jpg")
    let bytes = Data("not a JPEG".utf8)
    try bytes.write(to: url)

    let failure = removeLocation(from: url)

    guard case .unreadable = failure as? LocationRemoval.Failure else {
      return XCTFail("Expected unreadable, got \(String(describing: failure))")
    }
    XCTAssertEqual(try Data(contentsOf: url), bytes)
  }

  func testAPictureIsToldByItsContentWhereItsNameSaysNothing() throws {
    let photo = try Data(contentsOf: photo(.jpeg, withLocation: true))
    for name in ["photo.jfif", "photo.mpo", "photo.unknown", "photo.pdf", "photo"] {
      let url = folder.appendingPathComponent(name)
      try photo.write(to: url)
      XCTAssertTrue(try hasLocation(url), name)

      XCTAssertNil(removeLocation(from: url, picturesOnly: true), name)

      XCTAssertFalse(try hasLocation(url), name)
    }
  }

  func testATiffAPhotoshopFileAndARawPhotoReadAsATiffAreReportedAndStayAsTheyWere() throws {
    let tiff = try Data(contentsOf: photo(.tiff, withLocation: true))
    let photoshop = try Data(contentsOf: photo(Self.photoshop, withLocation: true))
    for (name, bytes) in [
      ("photo.tiff", tiff), ("photo.nef", tiff), ("photo.dng", tiff), ("photo.mef", tiff),
      ("photo", tiff), ("photo.psd", photoshop), ("layers", photoshop),
    ] {
      let url = folder.appendingPathComponent(name)
      try bytes.write(to: url)
      XCTAssertTrue(try hasLocation(url), name)

      let failure = removeLocation(from: url, picturesOnly: true)

      guard case .notCopied = failure as? LocationRemoval.Failure else {
        XCTFail("Expected notCopied for \(name), got \(String(describing: failure))")
        continue
      }
      XCTAssertEqual(try Data(contentsOf: url), bytes, name)
    }
  }

  func testATiffOrPhotoshopFileWithoutLocationIsNotReported() throws {
    for type in [.tiff, Self.photoshop] {
      let url = try photo(type, withLocation: false)

      XCTAssertNil(removeLocation(from: url, picturesOnly: true), type.identifier)
    }
  }

  func testAPictureOfATypeOnlyImageIOKnowsIsNotReportedWithoutALocation() throws {
    let url = folder.appendingPathComponent("photo.jpg")
    try Data("P1\n2 2\n1 0\n0 1\n".utf8).write(to: url)
    let type = try XCTUnwrap(CGImageSourceGetType(source(url)) as String?)
    XCTAssertNil(UTType(type), type)

    XCTAssertNil(removeLocation(from: url, picturesOnly: true))
  }

  func testOnlyAPictureThatShouldOpenIsReportedAsUnreadable() throws {
    for (name, asks) in [
      ("photo.nef", true), ("photo.JPG", true), ("logo.svg", false), ("scan.pict", false),
      ("drawing.ai", false), ("letter.pdf", false), ("key.p12", false), ("notes", false),
    ] {
      let url = folder.appendingPathComponent(name)
      try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8).write(to: url)

      XCTAssertEqual(removeLocation(from: url, picturesOnly: true) != nil, asks, name)
    }
  }

  func testAVideosLocationIsTakenOutInPlaceAndNothingElseChanges() throws {
    let xmp = Self.packet(Self.droneXmp)
    let position = Data("+52.5200+013.4050+034.000/".utf8)
    func video(_ xyz: Data, _ loci: Data, _ gps: Data, _ xmpBox: Data, _ uuid: Data, _ value: Data)
      -> Data
    {
      Self.box("ftyp", Data("isom".utf8) + Data(count: 4) + Data("isom".utf8))
        + Self.box(
          "moov",
          Self.box("udta", xyz + Self.box("\u{A9}nam", Data("A walk".utf8)) + xmpBox)
            + Self.appleMetadata([
              ("com.apple.quicktime.location.ISO6709", value),
              ("com.apple.quicktime.make", Data("Apple".utf8)),
            ])
            + Self.box(
              "trak", Self.box("udta", loci) + Self.box("mdia", Data(repeating: 3, count: 24))))
        + gps + uuid + Self.box("mdat", Data("\u{A9}xyz loci GPSLatitude".utf8))
    }
    func freed(_ box: Data) -> Data { Self.box("free", Data(count: box.count - 8)) }
    let xyz = Self.box("\u{A9}xyz", Data([0, 18, 0x15, 0xC7]) + position.prefix(18))
    let loci = Self.box("loci", Data(repeating: 1, count: 30))
    let gps = Self.box("gps ", Data(repeating: 1, count: 70_000))
    let xmpBox = Self.box("XMP_", xmp)
    let uuid = Self.box("uuid", Self.xmpID + xmp)

    for name in ["video.mp4", "video.3gp", "video.mov"] {
      let url = folder.appendingPathComponent(name)
      try video(xyz, loci, gps, xmpBox, uuid, position).write(to: url)

      XCTAssertNil(removeLocation(from: url), name)

      XCTAssertEqual(
        try Data(contentsOf: url),
        video(freed(xyz), freed(loci), freed(gps), freed(xmpBox), freed(uuid), Data(count: 26)),
        name)
    }
  }

  func testAVideosLocationIsFoundInIsoMetadataAndHoweverABoxesSizeIsGiven() throws {
    let xyz = Data("+52.5200+013.4050/".utf8)
    let place = Self.box("\u{A9}xyz", xyz)
    let located: [(Data, Data)] = [
      (
        Self.box("moov", Self.box("udta", place), size64: true),
        Self.box("moov", Self.box("udta", Self.box("free", Data(count: 18))), size64: true)
      ),
      (
        Self.box("gps ", xyz, size64: true), Self.box("free", Data(count: 18), size64: true)
      ),
      (
        Data(count: 4) + Self.box("moov", Self.box("udta", place)).dropFirst(4),
        Data(count: 4)
          + Self.box("moov", Self.box("udta", Self.box("free", Data(count: 18)))).dropFirst(4)
      ),
      (
        Self.isoMetadata(
          Self.box("xml ", Data(count: 4) + Data(Self.droneXmp.utf8))
            + Self.box("ilst", Self.item("\u{A9}xyz", xyz))),
        Self.isoMetadata(
          Self.box("free", Data(count: 4 + Self.droneXmp.utf8.count))
            + Self.box("ilst", Self.box("free", Data(count: Self.item("\u{A9}xyz", xyz).count - 8)))
        )
      ),
    ]
    let start = Self.box("ftyp", Data("mp42".utf8) + Data(count: 4)) + Self.box("mdat", xyz)
    for (index, (before, after)) in located.enumerated() {
      let url = folder.appendingPathComponent("video.mp4")
      try (start + before).write(to: url)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      XCTAssertEqual(try Data(contentsOf: url), start + after, "\(index)")
    }
  }

  func testAVideoWithoutLocationIsNotWrittenTo() throws {
    let title = Self.droneXmp.replacingOccurrences(
      of: "<rdf:Description(.|\\s)*</rdf:Description>",
      with: """
        <rdf:Description rdf:about="" xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
          xmlns:gps="http://example.com/gps/"
          photoshop:Headline="High altitude ride, latitude 52, GPS on"/>
        """, options: .regularExpression)
    let xml =
      "<NonRealTimeMeta><Item name=\"CaptureGammaEquation\" value=\"rec709\"/></NonRealTimeMeta>"
    let boxes = [
      Self.box("moov", Self.box("udta", Self.box("\u{A9}nam", Data("A walk".utf8)))),
      Self.box("moov", Self.box("udta", Self.box("\u{A9}xyz", Data(count: 18)))),
      Self.box(
        "moov", Self.appleMetadata([("com.apple.quicktime.location.ISO6709", Data(count: 18))])),
      Self.isoMetadata(Self.box("xml ", Data(count: 4) + Data(xml.utf8))),
      Self.box("uuid", Data(repeating: 1, count: 16) + Data(Self.droneXmp.utf8)),
      Self.box("uuid", Self.xmpID + Self.packet(title)),
      Self.box("moov", Self.box("trak", Self.box("mdia", Self.box("\u{A9}xyz", Data("x".utf8))))),
      Data([0, 0, 0, 4]) + Data("moov".utf8),
      Data([0x7F, 0xFF, 0xFF, 0xFF]) + Data("moov".utf8) + Data(count: 8),
      Data([0, 0, 0, 1]) + Data("moov".utf8) + Data(repeating: 0xFF, count: 8),
    ]
    for (index, box) in boxes.enumerated() {
      let url = folder.appendingPathComponent("video.mov")
      let video = Self.box("ftyp", Data("qt  ".utf8) + Data(count: 4)) + box
      try video.write(to: url)
      let modified = Date(timeIntervalSince1970: 1_700_000_000)
      try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      XCTAssertEqual(try Data(contentsOf: url), video, "\(index)")
      XCTAssertEqual(try modificationDate(url), modified, "\(index)")
    }
  }

  func testAPositionIsFoundInAnyXmlOfAVideo() throws {
    let target = Self.droneXmp.replacingOccurrences(
      of: "<rdf:Description(.|\\s)*</rdf:Description>",
      with: """
        <rdf:Description rdf:about="" xmlns:drone-dji="http://www.dji.com/drone-dji/1.0/"
          drone-dji:LRFTargetLat="52.521234"/>
        """, options: .regularExpression)
    let camera = "<NonRealTimeMeta><Item name=\"Latitude\" value=\"52:31:12\"/></NonRealTimeMeta>"
    let outerNamespace = Self.droneXmp
      .replacingOccurrences(
        of: "<rdf:Description(.|\\s)*</rdf:Description>",
        with: """
          <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" dc:source="a"/>
          <rdf:Description rdf:about="" d:LRFTargetLat="52.521234"/>
          """, options: .regularExpression
      )
      .replacingOccurrences(
        of: "<x:xmpmeta ", with: "<x:xmpmeta xmlns:d=\"http://www.dji.com/drone-dji/1.0/\" ")
    let plain = target.replacingOccurrences(of: "drone-dji:LRFTargetLat=\"52.521234\"", with: "")
    for (index, box) in [
      Self.box("uuid", Self.xmpID + Self.packet(target)),
      Self.box("uuid", Self.xmpID + Self.packet(target) + Data(count: 9)),
      Self.box("uuid", Self.xmpID + Self.packet(outerNamespace)),
      Self.box("uuid", Self.xmpID + Self.packet(plain) + Self.packet(Self.droneXmp)),
      Self.box("uuid", Self.xmpID + target.data(using: .utf16LittleEndian)!),
      Self.box("moov", Self.box("udta", Self.box("XMP_", Data(target.utf8)))),
      Self.isoMetadata(Self.box("xml ", Data(count: 4) + Data(camera.utf8))),
    ].enumerated() {
      let url = folder.appendingPathComponent("video.mp4")
      try box.write(to: url)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      let left = String(decoding: try Data(contentsOf: url).filter { $0 != 0 }, as: UTF8.self)
      XCTAssertFalse(left.contains("52"), "\(index)")
    }
  }

  func testAVideoWhoseBoxesAreNotAllReadIsReported() throws {
    for (name, video) in [
      ("many.mp4", Data((0..<100_001).flatMap { _ in Self.emptyBox })),
      ("large.mp4", Data((0..<3).flatMap { _ in Self.box("XMP_", Data(count: 3 << 20)) })),
    ] {
      let url = folder.appendingPathComponent(name)
      try video.write(to: url)

      let failure = removeLocation(from: url)

      guard case .unreadable = failure as? LocationRemoval.Failure else {
        XCTFail("Expected unreadable for \(name), got \(String(describing: failure))")
        continue
      }
    }
  }

  func testDeeplyNestedBoxesAreWalkedSafelyOnABackgroundThread() async throws {
    let url = folder.appendingPathComponent("video.mp4")
    let depth = 20_000
    try Data(
      (0..<depth).flatMap { Self.bytes(UInt32(8 * (depth - $0))) + Data("moov".utf8) }
    ).write(to: url)

    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      DispatchQueue.global().async {
        done.resume(with: Result { try LocationRemoval.remove(from: url) })
      }
    }
  }

  func testAVideosLocationOutsideTheBoxesLookedAtIsReported() async throws {
    let url = folder.appendingPathComponent("video.mov")
    let metadata = Self.appleMetadata(
      [("\u{A9}xyz", Data("+52.5200+013.4050/".utf8))], namespace: "udta")
    try await writeVideo(to: url, type: .mov, location: nil)
    try addToMovie(metadata, in: url)

    let failure = removeLocation(from: url)

    guard case .locationKept = failure as? LocationRemoval.Failure else {
      return XCTFail("Expected locationKept, got \(String(describing: failure))")
    }
  }

  func testANumberUnderAnAppleLocationKeyIsZeroedAndNotReported() async throws {
    let url = folder.appendingPathComponent("video.mov")
    let key = "com.apple.quicktime.location.accuracy.horizontal"
    let accuracy = Self.appleMetadata([(key, Self.bytes((14.98).bitPattern))], type: 24)
    try await writeVideo(to: url, type: .mov, location: nil)
    try addToMovie(accuracy, in: url)
    let before = try Data(contentsOf: url)
    XCTAssertEqual(AVURLAsset(url: url).metadata.compactMap(\.numberValue), [14.98])

    XCTAssertNil(removeLocation(from: url))

    let zeroed = Self.appleMetadata([(key, Data(count: 8))], type: 24)
    XCTAssertEqual(try Data(contentsOf: url), before.dropLast(accuracy.count) + zeroed)
  }

  func testAWrittenVideoLosesItsLocationAndKeepsItsFrames() async throws {
    for (name, type, key) in [
      ("video.mp4", AVFileType.mp4, AVMetadataIdentifier.identifier3GPUserDataLocation),
      ("video.mov", .mov, .quickTimeUserDataLocationISO6709),
      ("apple.mov", .mov, .quickTimeMetadataLocationISO6709),
    ] {
      let url = folder.appendingPathComponent(name)
      try await writeVideo(to: url, type: type, location: key)
      let framesBefore = try frames(url)
      XCTAssertEqual(framesBefore.count, 3, name)
      XCTAssertFalse(positions(url).isEmpty, name)

      XCTAssertNil(removeLocation(from: url), name)

      XCTAssertEqual(positions(url), [], name)
      XCTAssertEqual(try frames(url), framesBefore, name)
    }
  }

  func testAVideoThatSaysWhereEachMomentWasFilmedIsReported() async throws {
    let url = folder.appendingPathComponent("track.mov")
    try await writeVideo(to: url, type: .mov, location: nil, withLocationTrack: true)
    let before = try Data(contentsOf: url)

    let failure = removeLocation(from: url)

    guard case .locationKept = failure as? LocationRemoval.Failure else {
      return XCTFail("Expected locationKept, got \(String(describing: failure))")
    }
    XCTAssertEqual(try Data(contentsOf: url), before)
  }

  func testAVideoStaysAsItIsWhereOnlyPicturesLoseTheirLocation() throws {
    let video = Self.box("moov", Self.box("udta", Self.box("\u{A9}xyz", Data("+52+013/".utf8))))
    for name in ["video.mp4", "video.m4v", "video.unknown"] {
      let url = folder.appendingPathComponent(name)
      try video.write(to: url)

      XCTAssertNil(removeLocation(from: url, picturesOnly: true), name)

      XCTAssertEqual(try Data(contentsOf: url), video, name)
    }
  }

  private func removeLocation(from url: URL, picturesOnly: Bool = false) -> Error? {
    do {
      try LocationRemoval.remove(from: url, picturesOnly: picturesOnly)
      return nil
    } catch {
      return error
    }
  }

  private static let xmpID = Data([
    0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8, 0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC,
  ])
  private static let emptyBox: [UInt8] = [0, 0, 0, 8] + Array("free".utf8)

  private static let photoshop = UTType("com.adobe.photoshop-image")!

  private static func bytes(_ number: some FixedWidthInteger) -> Data {
    withUnsafeBytes(of: number.bigEndian) { Data($0) }
  }

  private static func latin1(_ text: String) -> Data {
    Data(text.unicodeScalars.map { UInt8($0.value) })
  }

  private static func box(_ type: String, _ payload: Data, size64: Bool = false) -> Data {
    let name = latin1(type)
    return size64
      ? bytes(UInt32(1)) + name + bytes(UInt64(16 + payload.count)) + payload
      : bytes(UInt32(8 + payload.count)) + name + payload
  }

  private static func item(_ type: String, _ value: Data, valueType: UInt32 = 1) -> Data {
    box(type, box("data", bytes(valueType) + Data(count: 4) + value))
  }

  private static func packet(_ xmp: String) -> Data {
    Data(
      "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n\(xmp)\n<?xpacket end=\"w\"?>"
        .utf8
    )
  }

  private static let handler = box("hdlr", Data(count: 8) + Data("mdta".utf8) + Data(count: 13))

  private static func isoMetadata(_ children: Data) -> Data {
    box("moov", box("meta", Data(count: 4) + handler + children))
  }

  /// QuickTime's own form, whose items are named by their index into the keys.
  private static func appleMetadata(
    _ items: [(key: String, value: Data)], namespace: String = "mdta", type: UInt32 = 1
  ) -> Data {
    let keys = items.map {
      bytes(UInt32(8 + $0.key.unicodeScalars.count)) + latin1(namespace + $0.key)
    }
    let values = items.enumerated().map { index, entry in
      item(
        String(String.UnicodeScalarView(bytes(UInt32(index + 1)).map { Unicode.Scalar($0) })),
        entry.value, valueType: type)
    }
    return box(
      "meta",
      handler + box("keys", Data(count: 4) + bytes(UInt32(items.count)) + keys.reduce(Data(), +))
        + box("ilst", values.reduce(Data(), +)))
  }

  private func writeVideo(
    to url: URL, type: AVFileType, location: AVMetadataIdentifier?, withLocationTrack: Bool = false
  ) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: type)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48,
      ])
    let pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
    writer.add(input)
    if let location { writer.metadata = [Self.position(location)] }
    let positions = withLocationTrack ? try locationTrack(of: writer) : nil
    guard writer.startWriting() else { throw try XCTUnwrap(writer.error) }
    writer.startSession(atSourceTime: .zero)
    var frame: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &frame)
    for second in 0..<3 {
      let start = CMTime(value: CMTimeValue(second), timescale: 1)
      while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
      XCTAssertTrue(pictures.append(try XCTUnwrap(frame), withPresentationTime: start))
      if let positions {
        while !positions.assetWriterInput.isReadyForMoreMediaData {
          try await Task.sleep(nanoseconds: 1_000_000)
        }
        let range = CMTimeRange(start: start, duration: CMTime(value: 1, timescale: 1))
        XCTAssertTrue(
          positions.append(
            AVTimedMetadataGroup(
              items: [Self.position(.quickTimeMetadataLocationISO6709)], timeRange: range)))
      }
    }
    for input in writer.inputs { input.markAsFinished() }
    await writer.finishWriting()
    if let error = writer.error { throw error }
  }

  /// AVAssetWriter puts `moov` last, so a box added to it moves no sample.
  private func addToMovie(_ box: Data, in url: URL) throws {
    var video = try Data(contentsOf: url)
    let type = try XCTUnwrap(video.range(of: Data("moov".utf8), options: .backwards))
    let start = type.lowerBound - 4
    let size = video.count - start
    XCTAssertEqual(video[start..<type.lowerBound], Self.bytes(UInt32(size)))
    video.replaceSubrange(start..<type.lowerBound, with: Self.bytes(UInt32(size + box.count)))
    try (video + box).write(to: url)
  }

  private func locationTrack(of writer: AVAssetWriter) throws -> AVAssetWriterInputMetadataAdaptor {
    var description: CMFormatDescription?
    CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
      allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
      metadataSpecifications: [
        [
          kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier:
            kCMMetadataIdentifier_QuickTimeMetadataLocation_ISO6709,
          kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType:
            kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709,
        ]
      ] as CFArray, formatDescriptionOut: &description)
    let input = AVAssetWriterInput(
      mediaType: .metadata, outputSettings: nil, sourceFormatHint: try XCTUnwrap(description))
    writer.add(input)
    return AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
  }

  private static func position(_ identifier: AVMetadataIdentifier) -> AVMetadataItem {
    let item = AVMutableMetadataItem()
    item.identifier = identifier
    item.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
    item.value = "+52.5200+013.4050/" as NSString
    return item
  }

  private func positions(_ url: URL) -> [String] {
    AVURLAsset(url: url).metadata.compactMap(\.stringValue).filter { $0.contains("52.52") }
  }

  private func frames(_ url: URL) throws -> [Data] {
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
      track: try XCTUnwrap(asset.tracks(withMediaType: .video).first), outputSettings: nil)
    reader.add(output)
    reader.startReading()
    var frames: [Data] = []
    while let sample = output.copyNextSampleBuffer() {
      if let block = CMSampleBufferGetDataBuffer(sample) { frames.append(try block.dataBytes()) }
    }
    return frames
  }

  private func photo(_ type: UTType, withLocation: Bool) throws -> URL {
    let url = folder.appendingPathComponent("photo").appendingPathExtension(
      try XCTUnwrap(type.preferredFilenameExtension))
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    var properties: [CFString: Any] = [
      kCGImagePropertyOrientation: 6,
      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera"],
    ]
    if type == .png {
      properties[kCGImagePropertyPNGDictionary] = [kCGImagePropertyPNGTitle: "Garden"]
      properties[kCGImagePropertyDPIWidth] = 144
      properties[kCGImagePropertyDPIHeight] = 144
    }
    if withLocation {
      properties[kCGImagePropertyGPSDictionary] = Self.gps
    }
    CGImageDestinationAddImage(destination, try pattern(), properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      throw XCTSkip("Image I/O cannot write \(type.identifier) here")
    }
    return url
  }

  private static let gps: [CFString: Any] = [
    kCGImagePropertyGPSLatitude: 52.52,
    kCGImagePropertyGPSLatitudeRef: "N",
    kCGImagePropertyGPSLongitude: 13.405,
    kCGImagePropertyGPSLongitudeRef: "E",
  ]

  /// Length, type, data and CRC-32, to go after the 8-byte signature and the 25-byte IHDR.
  private static func pngChunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
    let typed = Array(type.utf8) + data
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in typed {
      crc ^= UInt32(byte)
      for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }
    return withUnsafeBytes(of: UInt32(data.count).bigEndian, Array.init) + typed
      + withUnsafeBytes(of: (crc ^ 0xFFFF_FFFF).bigEndian, Array.init)
  }

  /// As DJI drones write it (their own misspelt "Longtitude" included), with the IPTC
  /// location structures as photo tools add them.
  private static let droneXmp = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:drone-dji="http://www.dji.com/drone-dji/1.0/"
        xmlns:Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/"
        drone-dji:GpsLatitude="+52.520000" drone-dji:GpsLongtitude="+13.405000"
        drone-dji:AbsoluteAltitude="+34.50" drone-dji:LRFTargetLat="52.521234"
        drone-dji:GimbalYawDegree="+90.00">
       <Iptc4xmpExt:LocationCreated rdf:parseType="Resource">
        <Iptc4xmpExt:GPSLatitude>52,31.2N</Iptc4xmpExt:GPSLatitude>
        <Iptc4xmpExt:City>Berlin</Iptc4xmpExt:City>
       </Iptc4xmpExt:LocationCreated>
       <Iptc4xmpExt:LocationShown>
        <rdf:Bag>
         <rdf:li rdf:parseType="Resource">
          <Iptc4xmpExt:GPSLongitude>13,24.3E</Iptc4xmpExt:GPSLongitude>
         </rdf:li>
        </rdf:Bag>
       </Iptc4xmpExt:LocationShown>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """

  private func photo(_ type: UTType, xmp: String) throws -> URL {
    let url = folder.appendingPathComponent("drone").appendingPathExtension(
      try XCTUnwrap(type.preferredFilenameExtension))
    let metadata = try XCTUnwrap(CGImageMetadataCreateFromXMPData(Data(xmp.utf8) as CFData))
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImageAndMetadata(destination, try pattern(), metadata, nil)
    guard CGImageDestinationFinalize(destination) else {
      throw XCTSkip("Image I/O cannot write \(type.identifier) here")
    }
    return url
  }

  private func xmp(_ url: URL) throws -> String {
    guard let metadata = CGImageSourceCopyMetadataAtIndex(try source(url), 0, nil),
      let data = CGImageMetadataCreateXMPData(metadata, nil)
    else { return "" }
    return String(decoding: data as Data, as: UTF8.self)
  }

  private func assertNoPosition(in xmp: String, line: UInt = #line) {
    for value in [
      "52.520000", "13.405000", "34.50", "52.521234", "52,31.2N", "13,24.3E", "GpsLatitude",
      "LocationCreated", "LocationShown",
    ] {
      XCTAssertFalse(xmp.contains(value), "\(value) stayed", line: line)
    }
  }

  private func pattern() throws -> CGImage {
    let context = try XCTUnwrap(
      CGContext(
        data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    for x in stride(from: 0, to: 64, by: 8) {
      for y in stride(from: 0, to: 48, by: 8) {
        context.setFillColor(
          red: CGFloat(x) / 64, green: CGFloat(y) / 48, blue: CGFloat((x + y) % 24) / 24, alpha: 1)
        context.fill(CGRect(x: x, y: y, width: 8, height: 8))
      }
    }
    return try XCTUnwrap(context.makeImage())
  }

  private func source(_ url: URL) throws -> CGImageSource {
    try XCTUnwrap(CGImageSourceCreateWithData(Data(contentsOf: url) as CFData, nil))
  }

  private func properties(_ url: URL) throws -> [CFString: Any] {
    try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(try source(url), 0, nil) as? [CFString: Any])
  }

  private func hasLocation(_ url: URL) throws -> Bool {
    let source = try source(url)
    return (0..<CGImageSourceGetCount(source)).contains { index in
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      let tags =
        CGImageSourceCopyMetadataAtIndex(source, index, nil)
        .flatMap { CGImageMetadataCopyTags($0) as? [CGImageMetadataTag] } ?? []
      return properties?[kCGImagePropertyGPSDictionary] != nil
        || tags.contains { (CGImageMetadataTagCopyName($0) as String?)?.hasPrefix("GPS") == true }
    }
  }

  private func pixels(_ url: URL) throws -> Data {
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try source(url), 0, nil))
    var data = Data(count: image.width * image.height * 4)
    try data.withUnsafeMutableBytes { buffer in
      let context = try XCTUnwrap(
        CGContext(
          data: buffer.baseAddress, width: image.width, height: image.height,
          bitsPerComponent: 8, bytesPerRow: image.width * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return data
  }

  private func modificationDate(_ url: URL) throws -> Date? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
  }
}
