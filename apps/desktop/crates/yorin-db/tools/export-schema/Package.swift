// swift-tools-version: 6.0
// Exports the iOS GRDB migrations (apps/ios MangaData `Schema.migrator()`) as one SQL file per migration into
// apps/desktop/crates/yorin-db/migrations. Run from the monorepo root: `just desktop-export-schema`.
// Not part of any build or CI job; it needs Xcode's Swift toolchain (macOS only).
import PackageDescription

let package = Package(
    name: "export-schema",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../../../../ios/Packages/MangaKit"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .executableTarget(
            name: "export-schema",
            dependencies: [
                .product(name: "MangaData", package: "MangaKit"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ]
)
