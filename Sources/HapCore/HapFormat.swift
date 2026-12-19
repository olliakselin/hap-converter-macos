import Foundation

/// The two HAP quality levels; each comes with or without alpha.
public enum HapQuality: String, CaseIterable, Identifiable {
    case hap
    case hapQ = "hap_q"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hap: "Hap"
        case .hapQ: "Hap Q"
        }
    }
}

/// The ffmpeg `-format` value written to the file.
public enum HapFormat: String {
    case hap = "hap"
    case hapAlpha = "hap_alpha"
    case hapQ = "hap_q"
    case hapQAlpha = "hap_q_alpha" // needs patches/ffmpeg-hap-q-alpha.patch

    public init(quality: HapQuality, alpha: Bool) {
        switch (quality, alpha) {
        case (.hap, false): self = .hap
        case (.hap, true): self = .hapAlpha
        case (.hapQ, false): self = .hapQ
        case (.hapQ, true): self = .hapQAlpha
        }
    }

    public var title: String {
        switch self {
        case .hap: "Hap"
        case .hapAlpha: "Hap Alpha"
        case .hapQ: "Hap Q"
        case .hapQAlpha: "Hap Q Alpha"
        }
    }

    public var fileSuffix: String {
        switch self {
        case .hap: "_HAP"
        case .hapAlpha: "_HAPA"
        case .hapQ: "_HAPQ"
        case .hapQAlpha: "_HAPQA"
        }
    }

    public var summary: String {
        switch self {
        case .hap: "Smallest files."
        case .hapAlpha: "Keeps transparency. Files about 1.5–2× Hap."
        case .hapQ: "Better image quality. Files about 2× Hap."
        case .hapQAlpha: "Better image quality, keeps transparency. Files about 2.5× Hap."
        }
    }
}
