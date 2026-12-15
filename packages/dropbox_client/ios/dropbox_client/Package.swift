// swift-tools-version: 5.9
//
// iOS Swift package for the local dropbox_client fork.
// ObjectiveDropboxOfficial comes from the git submodule at
// Vendor/dropbox-sdk-obj-c (tag 7.4.2). Clone it with
// `git submodule update --init --recursive` before building.

import PackageDescription

let package = Package(
    name: "dropbox_client",
    platforms: [
        .iOS("15.0"),
    ],
    products: [
        .library(name: "dropbox-client", targets: ["dropbox_client"]),
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
    ],
    targets: [
        .target(
            name: "dropbox_client",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "ObjectiveDropboxOfficial",
            ],
            path: "Sources/dropbox_client",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .headerSearchPath("../ObjectiveDropboxOfficial/include"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/Internal"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/Internal/Networking"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/Internal/OAuth"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/Internal/Resources"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/PlatformInternal/iOS"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Headers/Umbrella"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Platform/ObjectiveDropboxOfficial_iOS"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Platform/ObjectiveDropboxOfficial_iOS/OfficialPartners/OpenWith"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Account/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Async/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Auth/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Check/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Common/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Contacts/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/FileProperties/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/FileRequests/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Files/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Openid/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Paper/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/SecondaryEmails/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/SeenState/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Sharing/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Team/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/TeamCommon/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/TeamLog/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/TeamPolicies/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/Users/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/ApiObjects/UsersCommon/Headers"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/Client"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/Resources"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/Routes"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Generated/Routes/RouteObjects"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Handwritten"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Handwritten/Networking"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Handwritten/OAuth"),
                .headerSearchPath("../ObjectiveDropboxOfficial/src/Shared/Handwritten/Resources"),
            ],
            linkerSettings: [
                .linkedFramework("UIKit"),
            ]
        ),
        .target(
            name: "ObjectiveDropboxOfficial",
            dependencies: [],
            path: "Sources/ObjectiveDropboxOfficial",
            exclude: [
                "src/Platform/ObjectiveDropboxOfficial_macOS",
                "src/ObjectiveDropboxOfficial.xcodeproj",
            ],
            resources: [
                .process("src/PrivacyInfo.xcprivacy"),
            ],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("src/Headers/Internal"),
                .headerSearchPath("src/Headers/Internal/Networking"),
                .headerSearchPath("src/Headers/Internal/OAuth"),
                .headerSearchPath("src/Headers/Internal/Resources"),
                .headerSearchPath("src/Headers/PlatformInternal/iOS"),
                .headerSearchPath("src/Headers/Umbrella"),
                .headerSearchPath("src/Platform/ObjectiveDropboxOfficial_iOS"),
                .headerSearchPath("src/Platform/ObjectiveDropboxOfficial_iOS/OfficialPartners/OpenWith"),
                .headerSearchPath("src/Shared/Generated"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Account/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Async/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Auth/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Check/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Common/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Contacts/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/FileProperties/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/FileRequests/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Files/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Openid/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Paper/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/SecondaryEmails/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/SeenState/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Sharing/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Team/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/TeamCommon/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/TeamLog/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/TeamPolicies/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/Users/Headers"),
                .headerSearchPath("src/Shared/Generated/ApiObjects/UsersCommon/Headers"),
                .headerSearchPath("src/Shared/Generated/Client"),
                .headerSearchPath("src/Shared/Generated/Resources"),
                .headerSearchPath("src/Shared/Generated/Routes"),
                .headerSearchPath("src/Shared/Generated/Routes/RouteObjects"),
                .headerSearchPath("src/Shared/Handwritten"),
                .headerSearchPath("src/Shared/Handwritten/Networking"),
                .headerSearchPath("src/Shared/Handwritten/OAuth"),
                .headerSearchPath("src/Shared/Handwritten/Resources"),
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("UIKit"),
                .linkedFramework("SafariServices"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
    ]
)
