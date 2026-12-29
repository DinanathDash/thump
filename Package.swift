// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Thump",
    platforms: [.macOS(.v14)],
    products: [
        // A droplet is a loadable bundle, so its product is a dynamic library.
        // Do not make it static: the app already carries DroppyKit, and a
        // second copy inside the droplet gives the same type two metadata
        // records, which fails every cast between them.
        .library(name: "Thump", type: .dynamic, targets: ["Thump"])
    ],
    dependencies: [
        .package(url: "https://gitlab.com/droppyformac1/droppykit.git", from: "1.36.0")
    ],
    targets: [
        .target(
            name: "Thump",
            dependencies: [.product(name: "DroppyKit", package: "droppykit")],
            exclude: ["Localizable.xcstrings"]
        ),
        .executableTarget(
            name: "ThumpHarness",
            dependencies: [
                "Thump",
                .product(name: "DroppyKitHarness", package: "droppykit")
            ],
            exclude: ["Scripts"]
        ),
        .testTarget(
            name: "ThumpTests",
            dependencies: [
                "Thump",
                .product(name: "DroppyKitHarness", package: "droppykit")
            ]
        )
    ]
)
