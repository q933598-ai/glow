import QtQuick
import qs.config
import qs.services
import qs.widgets

// Small two-bay server rack, drawn on the same pixel grid as the Glow shield.
PxIcon {
    id: root

    property color tint: Skin.accent
    property int iconPixel: Skin.px(1)

    pixel: iconPixel
    bitmap: [
        "..########..",
        ".##########.",
        "############",
        "##oooooooo##",
        "##oooooooo##",
        "##......oo##",
        "############",
        "##oooooooo##",
        "##oooooooo##",
        "##......oo##",
        "############",
        "..########.."
    ]
    ink: Skin.text
    fill: tint
    fill2: Theme.accent2
    fill3: Theme.accent3
    light: Theme.accent3
    body: Skin.surface
}
