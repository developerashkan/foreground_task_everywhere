// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "foreground_task_everywhere",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(
            name: "foreground-task-everywhere",
            targets: ["foreground_task_everywhere", "foreground_task_everywhere_early_registration"]
        )
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "foreground_task_everywhere",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        ),
        .target(
            name: "foreground_task_everywhere_early_registration",
            dependencies: ["foreground_task_everywhere"],
            cSettings: [
                .headerSearchPath("include/foreground_task_everywhere_early_registration")
            ]
        )
    ]
)
