import CoreGraphics

public struct DisconnectTrialNotice {
    public struct Screen {
        public let id: UInt32
        public let isBuiltIn: Bool
        public let visibleFrame: CGRect
        public let isMain: Bool

        public init(id: UInt32, isBuiltIn: Bool, visibleFrame: CGRect, isMain: Bool) {
            self.id = id
            self.isBuiltIn = isBuiltIn
            self.visibleFrame = visibleFrame
            self.isMain = isMain
        }
    }

    public let screenID: UInt32
    public let frame: CGRect
    public let countdownText: String

    /// Receives the currently visible screens in AppKit's bottom-left coordinate system.
    /// With the built-in panel disabled only an external can show the notice.
    /// With an external monitor disabled, the built-in panel may show it too.
    public static func presentation(disconnectTrialSeconds: Int?, screens: [Screen],
                                    allowBuiltIn: Bool = false) -> Self? {
        guard let seconds = disconnectTrialSeconds else { return nil }
        let externals = screens.filter { (allowBuiltIn || !$0.isBuiltIn) && !$0.visibleFrame.isEmpty }
        guard let screen = externals.first(where: \.isMain) ?? externals.first else { return nil }

        let available = screen.visibleFrame
        let width = min(360, available.width)
        let height = min(160, available.height)
        let upperThirdMidY = available.maxY - available.height / 6
        let frame = CGRect(x: available.midX - width / 2,
                           y: min(upperThirdMidY - height / 2, available.maxY - height),
                           width: width, height: height)
        return Self(screenID: screen.id, frame: frame, countdownText: "Se reconectará en \(seconds) s")
    }
}
