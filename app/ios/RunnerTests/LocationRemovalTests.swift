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

  func testAJpegLosesTheLocationInAnExifSegmentImageIOShowsNoLocationOf() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let exif = Self.exif(gps: Self.coordinates)
    let cleared = Self.segment(Data(count: exif.count))
    let fill = Data(repeating: 0xFF, count: 5)
    for place in try [behindFirstTable(original), scan(original)] {
      for (located, expected) in [
        (Self.segment(exif), cleared), (fill + Self.segment(exif), fill + cleared),
        (Self.segment(exif) + Self.segment(exif), cleared + cleared),
      ] {
        try original.inserting(located, at: place).write(to: url)
        XCTAssertFalse(try hasLocation(url))

        XCTAssertNil(removeLocation(from: url))

        XCTAssertEqual(try Data(contentsOf: url), original.inserting(expected, at: place))
      }
    }
  }

  func testAJpegWhoseOnlyExifIsBehindATableLosesItsLocationAndKeepsItsOrientation() throws {
    let url = folder.appendingPathComponent("photo.jpg")
    let original = withoutMetadata(try Data(contentsOf: photo(.jpeg, withLocation: false)))
    let exif = Self.segment(Self.exif(orientation: 6, gps: Self.coordinates))
    try original.inserting(exif, at: behindFirstTable(original)).write(to: url)
    let pixelsBefore = try pixels(url)
    XCTAssertTrue(try hasLocation(url))

    XCTAssertNil(removeLocation(from: url))

    XCTAssertFalse(try hasLocation(url))
    XCTAssertNil(try Data(contentsOf: url).range(of: Self.coordinates))
    XCTAssertEqual(try properties(url)[kCGImagePropertyOrientation] as? Int, 6)
    XCTAssertEqual(try pixels(url), pixelsBefore)
  }

  func testAJpegLosesTheLocationInXmpBehindATable() throws {
    let long = Self.droneXmp + String(repeating: " ", count: 70_000)
    let split = Self.extendedXmp(Data(long.utf8), partSize: 60_000)
    let named = try XCTUnwrap(Self.droneXmp.range(of: "GpsLat")?.upperBound)
    let cutInName = Self.extendedXmp(
      Data(Self.droneXmp.utf8), partSize: Self.droneXmp[..<named].utf8.count)
    let samples: [[Data]] = [
      [Self.segment(Self.xmpIdentifier + Self.packet(Self.droneXmp))], split, split.reversed(),
      cutInName,
    ]
    for (index, segments) in samples.enumerated() {
      let url = try photo(.jpeg, withLocation: false)
      let pixelsBefore = try pixels(url)
      let original = try Data(contentsOf: url)
      try original.inserting(Data(segments.joined()), at: behindFirstTable(original))
        .write(to: url)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      try assertNoPosition(in: xmp(url))
      assertNoPosition(in: String(decoding: try Data(contentsOf: url), as: UTF8.self))
      XCTAssertEqual(try properties(url)[kCGImagePropertyOrientation] as? Int, 6, "\(index)")
      XCTAssertEqual(try pixels(url), pixelsBefore, "\(index)")
    }
  }

  func testAJpegWithMetadataButNoLocationBehindATableIsNotWrittenTo() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let xmp = Data(Self.placelessXmp.utf8)
    let samples: [Data] = [
      Self.segment(Self.exif(orientation: 3)),
      Self.segment(Self.exif(gps: Data(count: 48))),
      Self.segment(Self.exif(nextDirectory: 0x7FFF_FFFF)),
      Self.segment(Data("Exif\0\0".utf8)),
      Self.segment(Self.xmpIdentifier + xmp),
      Data(Self.extendedXmp(xmp, partSize: 100).joined()),
      Self.segment(Data("Other\0GPSLatitude".utf8)),
      Data([0xFF, 0xFE, 0, 2]),
    ]
    for (index, segments) in samples.enumerated() {
      let photo = original.inserting(segments, at: try behindFirstTable(original))
      try photo.write(to: url)
      let modified = Date(timeIntervalSince1970: 1_700_000_000)
      try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      XCTAssertEqual(try Data(contentsOf: url), photo, "\(index)")
      XCTAssertEqual(try modificationDate(url), modified, "\(index)")
    }
  }

  func testAJpegWhoseSegmentsCannotAllBeReadIsReportedAndStaysAsItWas() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let exif = Self.exif(gps: Self.coordinates)
    let samples: [Data] = [
      Data([0xFF, 0xE1, 0, 0]) + exif,
      Data([0xFF, 0xE1, 0, 1]) + exif,
      Data([0xFF, 0xE1, 0, 9]) + exif,
      Data([0xFF, 0xE1, 0xFF, 0xFF]) + exif,
      Data("stray".utf8) + Self.segment(exif),
      Self.segment(exif.prefix(60)),
      Self.segment(Data("Exif\0\0".utf8) + exif.dropFirst(8)),
    ]
    for (index, segments) in samples.enumerated() {
      let photo = original.inserting(segments, at: try behindFirstTable(original))
      try photo.write(to: url)

      assertLocationKept(removeLocation(from: url), "\(index)")

      XCTAssertEqual(try Data(contentsOf: url), photo, "\(index)")
    }
  }

  func testAJpegLosesWhatIsLeftOfAnExtendedXmpWithoutAQuestion() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let place = try behindFirstTable(original)
    let parts = Self.extendedXmp(Data(Self.placelessXmp.utf8), partSize: 100)
    for (index, left) in [
      Data(parts.dropFirst().joined()), Data(parts.dropLast().joined()), parts[1],
      parts[0] + parts[0],
      Self.segment(Data("http://ns.adobe.com/xmp/extension/\0GPS".utf8)),
    ].enumerated() {
      try original.inserting(left, at: place).write(to: url)

      XCTAssertNil(removeLocation(from: url), "\(index)")

      let result = try Data(contentsOf: url)
      XCTAssertEqual(result.count, original.count + left.count, "\(index)")
      XCTAssertNil(result.range(of: Data("http://ns.adobe.com/xmp/extension/".utf8)), "\(index)")
      XCTAssertEqual(try properties(url)[kCGImagePropertyOrientation] as? Int, 6, "\(index)")
    }
  }

  func testXmpWithADocumentTypeCountsAsALocation() throws {
    // +ADw- is "<" in UTF-7.
    let utf7 = "<?xml version=\"1.0\" encoding=\"UTF-7\"?>+ADw-!DOCTYPE x>"
    for declaration in ["<!DOCTYPE x>", "<!DOCTYPE x [<!ENTITY a \"b\">]>", utf7] {
      let xmp = Data("\(declaration)\(Self.placelessXmp)".utf8)
      for (type, hidden) in [
        (UTType.jpeg, Self.segment(Self.xmpIdentifier + xmp)),
        (.png, try Self.textChunk("zTXt", "XML:com.adobe.xmp", xmp)),
      ] {
        let url = try photo(type, withLocation: false)
        let original = try Data(contentsOf: url)
        let place = type == .jpeg ? try behindFirstTable(original) : original.count - 12
        try original.inserting(hidden, at: place).write(to: url)

        XCTAssertNil(removeLocation(from: url), declaration)

        let cleared = type == .jpeg ? Self.segment(Data(count: hidden.count - 4)) : Data()
        XCTAssertEqual(
          try Data(contentsOf: url), original.inserting(cleared, at: place), declaration)
      }

      let url = folder.appendingPathComponent("video.mp4")
      try Self.box("moov", Self.box("udta", Self.box("XMP_", xmp))).write(to: url)
      XCTAssertNil(removeLocation(from: url), declaration)
      XCTAssertNil(try Data(contentsOf: url).range(of: xmp), declaration)
    }
  }

  func testXmpWithALongEnumerationDoesNotCrashABackgroundThread() async throws {
    let names = (0..<30_000).map { "a\($0)" }.joined(separator: "|")
    let xmp = Data("<!DOCTYPE x [<!ATTLIST e a (\(names)) #IMPLIED>]><x/>".utf8)
    let url = try photo(.png, withLocation: false)
    let original = try Data(contentsOf: url)
    let hidden = try Self.textChunk("zTXt", "XML:com.adobe.xmp", xmp)
    try original.inserting(hidden, at: original.count - 12).write(to: url)

    let failure = await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: self.removeLocation(from: url))
      }
    }

    XCTAssertNil(failure)
    XCTAssertEqual(try Data(contentsOf: url), original)
  }

  func testAJpegWhosePropertiesImageIODoesNotShowIsReported() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let place = try behindFirstTable(original)
    let exif = Self.segment(Self.exif(gps: Self.coordinates))
    let photo = original.prefix(place) + exif
    try photo.write(to: url)
    XCTAssertTrue(try properties(url).isEmpty)

    XCTAssertNotNil(removeLocation(from: url))

    XCTAssertEqual(try Data(contentsOf: url), photo)
  }

  func testAJpegCutShortAnywhereIsReadSafely() throws {
    let url = try photo(.jpeg, withLocation: false)
    let original = try Data(contentsOf: url)
    let place = try behindFirstTable(original)
    let exif = Self.segment(Self.exif(gps: Self.coordinates))
    let photo = original.inserting(exif, at: place)
    for count in 0..<photo.count where count < 40 || place..<place + exif.count + 8 ~= count {
      try photo.prefix(count).write(to: url)

      if removeLocation(from: url) == nil {
        XCTAssertNil(try Data(contentsOf: url).range(of: Self.coordinates), "\(count)")
      }
    }
  }

  func testAJpegThatWouldLoseItsOrientationWithItsLocationIsReported() throws {
    let url = folder.appendingPathComponent("photo.jpg")
    let original = withoutMetadata(try Data(contentsOf: photo(.jpeg, withLocation: false)))
    let exif = Self.exif(orientation: 6, gps: Self.coordinates, gpsInSecondDirectory: true)
    let photo = original.inserting(Self.segment(exif), at: 2)
    try photo.write(to: url)
    XCTAssertFalse(try hasLocation(url))
    XCTAssertEqual(try properties(url)[kCGImagePropertyOrientation] as? Int, 6)

    assertLocationKept(removeLocation(from: url))

    XCTAssertEqual(try Data(contentsOf: url), photo)
  }

  func testAPngLosesTheChunksWithALocationImageIOShowsNoneOfAndNothingElse() throws {
    let url = try photo(.png, withLocation: false)
    let original = try Data(contentsOf: url)
    let exif = Self.exif(gps: Self.coordinates)
    let xmp = Self.packet(Self.droneXmp)
    let hidden: [Data] = try [
      Self.textChunk("tEXt", "XML:com.adobe.xmp", xmp),
      Self.textChunk("zTXt", "XML:com.adobe.xmp", xmp),
      Self.chunk("eXIf", exif),
      Self.textChunk("zTXt", "Raw profile type APP1", Self.rawProfile(exif)),
      Self.textChunk(
        "tEXt", "Raw profile type APP1", Self.rawProfile(Self.xmpIdentifier + xmp)),
    ]
    let hiddenBehindTheImage: [Data] = try [
      Self.chunk("eXIf", exif.dropFirst(6)),
      Self.textChunk("iTXt", "XML:com.adobe.xmp", xmp),
      Self.chunk(
        "iTXt", Data("XML:com.adobe.xmp\0\u{1}\0en\0XMP\0".utf8) + Self.zlib(xmp)),
      Self.textChunk("tEXt", "Raw profile type exif", Self.rawProfile(exif)),
      Self.textChunk("zTXt", "Raw profile type exif", Self.rawProfile(exif)),
      Self.textChunk("zTXt", "Raw profile type exif", Self.rawProfile(exif.dropFirst(6))),
      Self.textChunk("zTXt", "Raw profile type xmp", Self.rawProfile(xmp)),
    ]
    let safe = Self.chunk("tEXt", Data("Comment\0A park".utf8))
    let end = original.count - 12
    var cases: [(Data, Int)] = hidden.map { ($0, 33) }
    cases += (hidden + hiddenBehindTheImage).map { ($0, end) }
    cases.append((Data((hidden + hiddenBehindTheImage).joined()), end))
    for (index, (chunk, place)) in cases.enumerated() {
      try original.inserting(safe + chunk + safe, at: place).write(to: url)
      XCTAssertFalse(try hasLocation(url), "\(index)")

      XCTAssertNil(removeLocation(from: url), "\(index)")

      XCTAssertEqual(
        try Data(contentsOf: url), original.inserting(safe + safe, at: place), "\(index)")
    }
  }

  func testAPngWithMetadataButNoLocationBehindTheImageIsNotWrittenTo() throws {
    let url = try photo(.png, withLocation: false)
    let original = try Data(contentsOf: url)
    let exif = Self.exif(orientation: 3)
    let xmp = Self.packet(Self.placelessXmp)
    let chunks: [Data] = try [
      Self.chunk("eXIf", exif),
      Self.chunk("eXIf", exif.dropFirst(6)),
      Self.chunk("eXIf", Data()),
      Self.textChunk("iTXt", "XML:com.adobe.xmp", xmp),
      Self.textChunk("tEXt", "XML:com.adobe.xmp", xmp),
      Self.textChunk("zTXt", "XML:com.adobe.xmp", xmp),
      Self.textChunk("zTXt", "Raw profile type exif", Self.rawProfile(exif)),
      Self.textChunk("tEXt", "Raw profile type xmp", Self.rawProfile(xmp)),
      Self.chunk("zTXt", Data("Raw profile type iptc\0not deflated".utf8)),
    ]
    let picture = original.inserting(Data(chunks.joined()), at: original.count - 12)
    try picture.write(to: url)
    let modified = Date(timeIntervalSince1970: 1_700_000_000)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)

    XCTAssertNil(removeLocation(from: url))

    XCTAssertEqual(try Data(contentsOf: url), picture)
    XCTAssertEqual(try modificationDate(url), modified)
  }

  func testAPngWithALocationThatIsCutShortIsReportedAndStaysAsItWas() throws {
    let url = try photo(.png, withLocation: true)
    let original = try Data(contentsOf: url)
    for count in [original.count - 1, original.count - 12, original.count - 40] {
      let picture = original.prefix(count)
      try picture.write(to: url)
      XCTAssertTrue(try hasLocation(url), "\(count)")

      let failure = removeLocation(from: url)

      guard case .unreadable = failure as? LocationRemoval.Failure else {
        XCTFail("Expected unreadable for \(count), got \(String(describing: failure))")
        continue
      }
      XCTAssertEqual(try Data(contentsOf: url), picture, "\(count)")
    }
  }

  func testAPngWhoseMetadataCannotBeReadIsReportedAndStaysAsItWas() throws {
    let url = try photo(.png, withLocation: false)
    let original = try Data(contentsOf: url)
    let xmp = Self.packet(Self.placelessXmp)
    let deflated = try Self.zlib(xmp)
    let keyword = Data("XML:com.adobe.xmp\0".utf8)
    let spaces = Data(repeating: 0x20, count: 3 << 20)
    let attributes = (0...5_000).map { "a\($0)=\"\"" }.joined(separator: " ")
    let samples: [Data] = try [
      Self.chunk("eXIf", Data("not Exif".utf8)),
      Self.chunk("eXIf", Self.exif(gps: Self.coordinates).prefix(60)),
      Self.chunk("zTXt", keyword + [0] + deflated.prefix(deflated.count / 2)),
      Self.chunk("zTXt", keyword),
      Self.chunk("zTXt", keyword + [1] + deflated),
      Self.chunk("iTXt", keyword + [0, 0] + Data("en".utf8)),
      Self.textChunk("zTXt", "XML:com.adobe.xmp", spaces + spaces + spaces),
      Data(repeatElement(Self.textChunk("zTXt", "XML:com.adobe.xmp", spaces), count: 3).joined()),
      Self.textChunk("tEXt", "XML:com.adobe.xmp", Data("<a \(attributes)/>".utf8)),
      Self.textChunk("tEXt", "Raw profile type exif", Data("\nexif\n 4\nMM?!\n".utf8)),
      Self.textChunk("tEXt", "Raw profile type exif", Data("MM".utf8)),
    ]
    for (index, chunks) in samples.enumerated() {
      let picture = original.inserting(chunks, at: original.count - 12)
      try picture.write(to: url)

      assertLocationKept(removeLocation(from: url), "\(index)")

      XCTAssertEqual(try Data(contentsOf: url), picture, "\(index)")
    }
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

  private func assertLocationKept(_ failure: Error?, _ message: String = "", line: UInt = #line) {
    guard case .locationKept = failure as? LocationRemoval.Failure else {
      return XCTFail(
        "Expected locationKept, got \(String(describing: failure)) \(message)", line: line)
    }
  }

  /// 52.5200123 and 13.4050456 as degrees, minutes and seconds.
  private static let coordinates = Data(
    [UInt32(525_200_123), 10_000_000, 0, 1, 0, 1, 134_050_456, 10_000_000, 0, 1, 0, 1]
      .map { bytes($0) }.joined())

  /// A JPEG segment's Exif: a directory with the camera's make, the GPS directory in it or in the
  /// one after it.
  private static func exif(
    orientation: UInt16? = nil, gps: Data? = nil, gpsInSecondDirectory: Bool = false,
    nextDirectory: UInt32 = 0
  ) -> Data {
    var entries = [exifEntry(0x10F, 2, 4, Data("Cam\0".utf8))]
    if let orientation { entries.append(exifEntry(0x112, 3, 1, bytes(orientation))) }
    let start = Data("Exif\0\0MM\0*".utf8) + bytes(UInt32(8))
    guard let gps else { return start + exifDirectory(entries, next: nextDirectory) }
    let firstSize = 2 + 12 * (entries.count + (gpsInSecondDirectory ? 0 : 1)) + 4
    let gpsStart = 8 + firstSize + (gpsInSecondDirectory ? 2 + 12 + 4 : 0)
    let pointer = exifEntry(0x8825, 4, 1, bytes(UInt32(gpsStart)))
    let valuesStart = gpsStart + 2 + 12 * 3 + 4
    let gpsDirectory = exifDirectory([
      exifEntry(0, 1, 4, Data([2, 3, 0, 0])),
      exifEntry(2, 5, 3, bytes(UInt32(valuesStart))),
      exifEntry(4, 5, 3, bytes(UInt32(valuesStart + 24))),
    ])
    let directories =
      gpsInSecondDirectory
      ? exifDirectory(entries, next: UInt32(8 + firstSize)) + exifDirectory([pointer])
      : exifDirectory(entries + [pointer], next: nextDirectory)
    return start + directories + gpsDirectory + gps
  }

  private static func exifDirectory(_ entries: [Data], next: UInt32 = 0) -> Data {
    bytes(UInt16(entries.count)) + Data(entries.joined()) + bytes(next)
  }

  private static func exifEntry(_ tag: UInt16, _ type: UInt16, _ count: UInt32, _ value: Data)
    -> Data
  {
    bytes(tag) + bytes(type) + bytes(count) + value + Data(count: 4 - value.count)
  }

  private static let xmpIdentifier = Data("http://ns.adobe.com/xap/1.0/\0".utf8)

  private static func segment(_ payload: Data) -> Data {
    Data([0xFF, 0xE1]) + bytes(UInt16(payload.count + 2)) + payload
  }

  private static func extendedXmp(_ packet: Data, partSize: Int) -> [Data] {
    stride(from: 0, to: packet.count, by: partSize).map { offset in
      segment(
        Data("http://ns.adobe.com/xmp/extension/\0".utf8) + Data(repeating: 0x41, count: 32)
          + bytes(UInt32(packet.count)) + bytes(UInt32(offset))
          + packet.dropFirst(offset).prefix(partSize))
    }
  }

  private func behindFirstTable(_ jpeg: Data) throws -> Int {
    let table = try XCTUnwrap(jpeg.range(of: Data([0xFF, 0xDB]))).upperBound
    return table + Int(jpeg[table]) << 8 + Int(jpeg[table + 1])
  }

  private func scan(_ jpeg: Data) throws -> Int {
    try XCTUnwrap(jpeg.range(of: Data([0xFF, 0xDA]))).lowerBound
  }

  private func withoutMetadata(_ jpeg: Data) -> Data {
    var rest = jpeg.dropFirst(2)
    while case 0xE0...0xEF = rest[rest.startIndex + 1] {
      rest = rest.dropFirst(2 + rest.dropFirst(2).prefix(2).reduce(0) { $0 << 8 + Int($1) })
    }
    return jpeg.prefix(2) + rest
  }

  private static func chunk(_ type: String, _ data: Data) -> Data {
    Data(pngChunk(type, Array(data)))
  }

  private static func textChunk(_ type: String, _ keyword: String, _ text: Data) throws -> Data {
    let start = Data("\(keyword)\0".utf8)
    switch type {
    case "zTXt": return chunk(type, start + [0] + (try zlib(text)))
    case "iTXt": return chunk(type, start + Data(count: 4) + text)
    default: return chunk(type, start + text)
    }
  }

  private static func zlib(_ data: Data) throws -> Data {
    let sums = data.reduce(into: (UInt32(1), UInt32(0))) { sums, byte in
      sums.0 = (sums.0 + UInt32(byte)) % 65_521
      sums.1 = (sums.1 + sums.0) % 65_521
    }
    let deflated = try (data as NSData).compressed(using: .zlib) as Data
    return Data([0x78, 0x9C]) + deflated + bytes(sums.1 << 16 | sums.0)
  }

  /// As ImageMagick writes it.
  private static func rawProfile(_ profile: Data) -> Data {
    let digits = profile.enumerated().map { index, byte in
      String(format: index % 36 == 35 ? "%02x\n" : "%02x", byte)
    }
    return Data("\nprofile\n\(String(format: "%8d", profile.count))\n\(digits.joined())\n".utf8)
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

  private static let placelessXmp = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/"
        xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" exif:GPSVersionID="2.2.0.0"
        photoshop:Headline="High altitude ride, latitude 52, GPS on"/>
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

extension Data {
  fileprivate func inserting(_ data: Data, at offset: Int) -> Data {
    prefix(offset) + data + dropFirst(offset)
  }
}
