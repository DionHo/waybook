import XCTest
@testable import WaybookKit

final class NASMediaTests: XCTestCase {
    func testWhichFilesCount() {
        XCTAssertEqual(NASMedia.isVideo("IMG_1234.HEIC"), false)
        XCTAssertEqual(NASMedia.isVideo("DSC0001.NEF"), false)
        XCTAssertEqual(NASMedia.isVideo("clip.MOV"), true)
        XCTAssertNil(NASMedia.isVideo("notes.txt"))
        XCTAssertNil(NASMedia.isVideo("._IMG_1234.JPG"))
        XCTAssertTrue(NASMedia.isSkippedFolder("@eaDir"))
        XCTAssertTrue(NASMedia.isSkippedFolder("#recycle"))
        XCTAssertFalse(NASMedia.isSkippedFolder("2026-08 Norwegen"))
    }

    func testDatesFromFileNames() {
        let tz = berlin
        XCTAssertEqual(NASMedia.date(fromFileName: "IMG_20260807_123456.jpg", timeZone: tz), t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertEqual(NASMedia.date(fromFileName: "PXL_20260807_123456789.mp4", timeZone: tz), t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertEqual(NASMedia.date(fromFileName: "2026-08-07 12.34.56.jpg", timeZone: tz), t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertEqual(NASMedia.date(fromFileName: "DJI_20260807123456_0001.JPG", timeZone: tz), t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertEqual(NASMedia.date(fromFileName: "IMG-20260807-WA0001.jpg", timeZone: tz), t("2026-08-07 12:00"))
        XCTAssertNil(NASMedia.date(fromFileName: "IMG_1234.HEIC", timeZone: tz))
        XCTAssertNil(NASMedia.date(fromFileName: "IMG_20261399_250000.jpg", timeZone: tz))
    }

    func testExifDates() {
        XCTAssertEqual(NASMedia.date(exif: "2026:08:07 12:34:56", offset: nil, timeZone: berlin), t("2026-08-07 12:34").addingTimeInterval(56))
        // Taken in Norway at summer time, written with its offset: the same moment.
        XCTAssertEqual(NASMedia.date(exif: "2026:08:07 12:34:56", offset: "+02:00", timeZone: TimeZone(identifier: "UTC")!),
                       t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertNil(NASMedia.date(exif: "0000:00:00 00:00:00", offset: nil, timeZone: berlin))
    }

    func testMovieHeaderDate() {
        // A tiny moov/mvhd box, version 0, created 2026-08-07 10:34:56 UTC.
        let seconds = UInt32(t("2026-08-07 12:34").addingTimeInterval(56).timeIntervalSince1970 + 2_082_844_800)
        var bytes: [UInt8] = [0, 0, 0, 108] + Array("mvhd".utf8) + [0, 0, 0, 0]
        bytes += withUnsafeBytes(of: seconds.bigEndian) { Array($0) }
        bytes += [UInt8](repeating: 0, count: 40)
        let data = Data([0, 0, 0, 8] + Array("free".utf8) + bytes)
        XCTAssertEqual(NASMedia.movieDate(in: data), t("2026-08-07 12:34").addingTimeInterval(56))
        XCTAssertNil(NASMedia.movieDate(in: Data(repeating: 0, count: 100)))
    }
}
