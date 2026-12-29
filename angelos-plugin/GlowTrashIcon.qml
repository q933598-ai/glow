import QtQuick
import qs.config
import qs.services
import qs.widgets

// An explicit bitmap keeps the delete control recognizable in every icon set.
PxIcon {
    id: root

    property color tint: Skin.warn
    property int iconPixel: Skin.px(1)

    pixel: iconPixel
    bitmap: [
        "..########..",
        "...##..##...",
        "############",
        ".##########.",
        ".##o####o##.",
        ".##o####o##.",
        ".##o####o##.",
        ".##o####o##.",
        ".##o####o##.",
        ".##########.",
        "..########..",
        "...######..."
    ]
    ink: Skin.text
    fill: tint
    fill2: Theme.accent2
    fill3: Theme.accent3
    light: Theme.accent3
    body: Skin.surface
}
