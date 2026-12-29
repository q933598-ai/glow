import QtQuick
import qs.config
import qs.services
import qs.widgets

// Glow's shield is drawn as a bitmap because the stock AngelOS pixel icon set
// deliberately falls back to the heart for names it does not contain.
PxIcon {
    id: root

    property color tint: Skin.accent
    property int iconPixel: Skin.px(2)

    pixel: iconPixel
    bitmap: [
        "...########...",
        "..##########..",
        ".############.",
        "##############",
        "##oooooooooo##",
        "##oooooooooo##",
        ".##oooooooo##.",
        "..##oooooo##..",
        "...##oooo##...",
        "....##oo##....",
        ".....####.....",
        "......##......"
    ]
    ink: Skin.text
    fill: tint
    fill2: Theme.accent2
    fill3: Theme.accent3
    light: Theme.accent3
    body: Skin.surface
    bad: Skin.danger
}
