// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkupCompare",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "/Users/tobygodat/Library/Developer/Xcode/DerivedData/Inkling-cbmghabtkhxtvggemprzqodbdgtv/SourcePackages/checkouts/swift-markdown")
    ],
    targets: [
        .systemLibrary(
            name: "CBridge",
            path: "Sources/CBridge"
        ),
        .target(
            name: "InklingCore",
            path: "Sources/InklingCore"
        ),
        .executableTarget(
            name: "MarkupCompare",
            dependencies: [
                "CBridge",
                "InklingCore",
                .product(name: "Markdown", package: "swift-markdown"),
            ],
            path: "Sources/MarkupCompare",
            linkerSettings: [
                .unsafeFlags(["-L.", "-lmarkup_bridge"])
            ]
        ),
    ]
)
