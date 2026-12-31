// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "adless",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "adless", targets: ["adless"])
    ],
    dependencies: [
        .package(path: "/home/user/ytdlp-apple"),
        .package(url: "https://github.com/b5i/YouTubeKit.git", exact: "2.8.0")
    ],
    targets: [
        .target(
            name: "adless",
            dependencies: [.product(name: "YTDLP", package: "ytdlp-apple"),
                .product(name: "YouTubeKit", package: "YouTubeKit")],
            path: "Sources/adless"
        )
    ]
)
