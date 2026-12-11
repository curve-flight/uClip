import Foundation

public enum ClipType: String, Codable, Sendable, CaseIterable {
    case text
    case image
    case file
}

public enum FilterTab: String, CaseIterable, Identifiable, Sendable {
    case all
    case text
    case image
    case file
    case favorite

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        case .favorite: return "收藏"
        }
    }

    public var iconName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .text: return "doc.text"
        case .image: return "photo"
        case .file: return "folder"
        case .favorite: return "star.fill"
        }
    }
}

public struct ClipItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let type: ClipType
    public let contentHash: String
    public var plainText: String
    public let rtfData: Data?
    public let htmlData: Data?
    public let hasRichFormatting: Bool
    public let filePaths: [String]
    public let blobPath: String?
    public let thumbPath: String?
    public let imageWidth: Int
    public let imageHeight: Int
    public let byteSize: Int
    public var ocrText: String
    public let sourceAppName: String?
    public let sourceBundleId: String?
    public var isPinned: Bool
    public var isFavorite: Bool
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: Int64,
        type: ClipType,
        contentHash: String,
        plainText: String,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        hasRichFormatting: Bool? = nil,
        filePaths: [String] = [],
        blobPath: String? = nil,
        thumbPath: String? = nil,
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        byteSize: Int = 0,
        ocrText: String = "",
        sourceAppName: String? = nil,
        sourceBundleId: String? = nil,
        isPinned: Bool = false,
        isFavorite: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.contentHash = contentHash
        self.plainText = plainText
        self.rtfData = rtfData
        self.htmlData = htmlData
        self.hasRichFormatting = hasRichFormatting ?? (rtfData != nil || htmlData != nil)
        self.filePaths = filePaths
        self.blobPath = blobPath
        self.thumbPath = thumbPath
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.byteSize = byteSize
        self.ocrText = ocrText
        self.sourceAppName = sourceAppName
        self.sourceBundleId = sourceBundleId
        self.isPinned = isPinned
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var displaySummary: String {
        switch type {
        case .text:
            return plainText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\r\n", with: "\n")
        case .image:
            if imageWidth > 0 && imageHeight > 0 {
                return "图片 \(imageWidth) × \(imageHeight)"
            }
            return "图片"
        case .file:
            if filePaths.isEmpty {
                return plainText
            }
            let firstName = URL(fileURLWithPath: filePaths[0]).lastPathComponent
            if filePaths.count == 1 {
                return firstName
            }
            return "\(firstName) 等 \(filePaths.count) 个文件"
        }
    }
}

public struct NewClipDraft: Sendable {
    public let type: ClipType
    public let contentHash: String
    public let plainText: String
    public let rtfData: Data?
    public let htmlData: Data?
    public let filePaths: [String]
    public let blobPath: String?
    public let thumbPath: String?
    public let imageWidth: Int
    public let imageHeight: Int
    public let byteSize: Int
    public let sourceAppName: String?
    public let sourceBundleId: String?

    public init(
        type: ClipType,
        contentHash: String,
        plainText: String,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        filePaths: [String] = [],
        blobPath: String? = nil,
        thumbPath: String? = nil,
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        byteSize: Int = 0,
        sourceAppName: String? = nil,
        sourceBundleId: String? = nil
    ) {
        self.type = type
        self.contentHash = contentHash
        self.plainText = plainText
        self.rtfData = rtfData
        self.htmlData = htmlData
        self.filePaths = filePaths
        self.blobPath = blobPath
        self.thumbPath = thumbPath
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.byteSize = byteSize
        self.sourceAppName = sourceAppName
        self.sourceBundleId = sourceBundleId
    }
}

public struct RemovedBlobPaths: Sendable {
    public let blobPath: String?
    public let thumbPath: String?

    public init(blobPath: String?, thumbPath: String?) {
        self.blobPath = blobPath
        self.thumbPath = thumbPath
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    // Carbon virtual key code: 9 = kVK_ANSI_V, optionKey = 2048
    public var hotKeyCode: UInt32
    public var hotKeyModifiers: UInt32
    public var maxHistoryCount: Int
    public var retentionDays: Int
    public var moveToTopOnPaste: Bool
    public var enableOCR: Bool
    public var ignoredBundleIds: [String]
    public var windowWidth: Double
    public var windowHeight: Double
    public var leftPaneRatio: Double
    public var showPreviewPane: Bool
    public var ocrPaneHeight: Double
    public var hideMenuBarIcon: Bool
    public var enableGlassEffect: Bool
    public var autoCheckUpdates: Bool
    public var skippedUpdateVersion: String?

    public static let defaultIgnoredBundleIds: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "org.keepassxc.keepassxc"
    ]

    public static let `default` = AppSettings(
        hotKeyCode: 9,          // V
        hotKeyModifiers: 2048,  // Option (⌥)
        maxHistoryCount: 1000,
        retentionDays: 30,
        moveToTopOnPaste: true,
        enableOCR: true,
        ignoredBundleIds: defaultIgnoredBundleIds,
        windowWidth: 780,
        windowHeight: 520,
        leftPaneRatio: 0.43,
        showPreviewPane: true,
        ocrPaneHeight: 110,
        hideMenuBarIcon: false,
        enableGlassEffect: true,
        autoCheckUpdates: true,
        skippedUpdateVersion: nil
    )

    public init(
        hotKeyCode: UInt32 = 9,
        hotKeyModifiers: UInt32 = 2048,
        maxHistoryCount: Int = 1000,
        retentionDays: Int = 30,
        moveToTopOnPaste: Bool = true,
        enableOCR: Bool = true,
        ignoredBundleIds: [String] = AppSettings.defaultIgnoredBundleIds,
        windowWidth: Double = 780,
        windowHeight: Double = 520,
        leftPaneRatio: Double = 0.43,
        showPreviewPane: Bool = true,
        ocrPaneHeight: Double = 110,
        hideMenuBarIcon: Bool = false,
        enableGlassEffect: Bool = true,
        autoCheckUpdates: Bool = true,
        skippedUpdateVersion: String? = nil
    ) {
        self.hotKeyCode = hotKeyCode
        self.hotKeyModifiers = hotKeyModifiers
        self.maxHistoryCount = maxHistoryCount
        self.retentionDays = retentionDays
        self.moveToTopOnPaste = moveToTopOnPaste
        self.enableOCR = enableOCR
        self.ignoredBundleIds = ignoredBundleIds
        self.windowWidth = windowWidth
        self.windowHeight = windowHeight
        self.leftPaneRatio = leftPaneRatio
        self.showPreviewPane = showPreviewPane
        self.ocrPaneHeight = ocrPaneHeight
        self.hideMenuBarIcon = hideMenuBarIcon
        self.enableGlassEffect = enableGlassEffect
        self.autoCheckUpdates = autoCheckUpdates
        self.skippedUpdateVersion = skippedUpdateVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        self.hotKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .hotKeyCode) ?? d.hotKeyCode
        self.hotKeyModifiers = try c.decodeIfPresent(UInt32.self, forKey: .hotKeyModifiers) ?? d.hotKeyModifiers
        self.maxHistoryCount = try c.decodeIfPresent(Int.self, forKey: .maxHistoryCount) ?? d.maxHistoryCount
        self.retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? d.retentionDays
        self.moveToTopOnPaste = try c.decodeIfPresent(Bool.self, forKey: .moveToTopOnPaste) ?? d.moveToTopOnPaste
        self.enableOCR = try c.decodeIfPresent(Bool.self, forKey: .enableOCR) ?? d.enableOCR
        self.ignoredBundleIds = try c.decodeIfPresent([String].self, forKey: .ignoredBundleIds) ?? d.ignoredBundleIds
        self.windowWidth = try c.decodeIfPresent(Double.self, forKey: .windowWidth) ?? d.windowWidth
        self.windowHeight = try c.decodeIfPresent(Double.self, forKey: .windowHeight) ?? d.windowHeight
        self.leftPaneRatio = try c.decodeIfPresent(Double.self, forKey: .leftPaneRatio) ?? d.leftPaneRatio
        self.showPreviewPane = try c.decodeIfPresent(Bool.self, forKey: .showPreviewPane) ?? d.showPreviewPane
        self.ocrPaneHeight = try c.decodeIfPresent(Double.self, forKey: .ocrPaneHeight) ?? d.ocrPaneHeight
        self.hideMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .hideMenuBarIcon) ?? d.hideMenuBarIcon
        self.enableGlassEffect = try c.decodeIfPresent(Bool.self, forKey: .enableGlassEffect) ?? d.enableGlassEffect
        self.autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? d.autoCheckUpdates
        self.skippedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .skippedUpdateVersion) ?? d.skippedUpdateVersion
    }
}

public struct RGBAValue: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public enum MergeSeparator: String, CaseIterable, Identifiable, Sendable {
    case newline
    case blankLine
    case space
    case comma
    case none

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newline: return "换行"
        case .blankLine: return "空行"
        case .space: return "空格"
        case .comma: return "逗号"
        case .none: return "直接拼接"
        }
    }

    public var value: String {
        switch self {
        case .newline: return "\n"
        case .blankLine: return "\n\n"
        case .space: return " "
        case .comma: return ", "
        case .none: return ""
        }
    }
}

