import QtQuick
import "."
import Quickshell
import Quickshell.Wayland
import qs.config
import qs.services
import qs.widgets
import qs.modules.bar

// Glow's anchored AngelOS popup. Its header owns the brand bitmap so it never
// falls back to AngelOS's heart placeholder for an unknown PxIcon name.
PopupWindow {
    id: root

    required property Item anchorItem
    property string title: ""
    property string panelId: title
    property string icon: "shield"
    property bool above: false
    readonly property string settingsSkin: Skin.mac ? "goldengate"
        : Config.settingsUi.skin === "windose" ? "windose"
        : Config.settingsUi.skin === "stream" ? "stream" : "classic"
    readonly property string displayTitle: Skin.mac ? String(title).replace(/\\.(exe|sh|bin)$/i, "") : title
    property int contentWidth: Skin.px(320)
    property int contentHeight: Skin.px(240)
    readonly property string outputName: anchorItem && anchorItem.QsWindow.window && anchorItem.QsWindow.window.screen
        ? anchorItem.QsWindow.window.screen.name : ""
    readonly property int pad: Skin.px(7)
    readonly property int headerHeight: Skin.controlHeight
    property string side: BarLayout.side
    default property alias content: holder.data

    function toggle() {
        PopupManager.toggle(root);
    }

    Component.onCompleted: PopupManager.registerPopup(root)
    Component.onDestruction: PopupManager.unregisterPopup(root)

    anchor.item: anchorItem
    anchor.rect.x: side === "left" ? anchorItem.width + Theme.u * 2 : side === "right" ? -Theme.u * 2 : 0
    anchor.rect.y: side ? 0 : Skin.mac
        ? (above ? -GoldenGate.px(4) : anchorItem.height + GoldenGate.px(4))
        : above ? -Theme.u * 2 : anchorItem.height + Theme.u * 2
    anchor.rect.width: side ? 1 : anchorItem.width
    anchor.rect.height: side ? anchorItem.height : 1
    anchor.edges: side === "left" ? Edges.Top | Edges.Right : side === "right" ? Edges.Top | Edges.Left : (above ? Edges.Top : Edges.Bottom) | Edges.Right
    anchor.gravity: side === "left" ? Edges.Bottom | Edges.Right : side === "right" ? Edges.Bottom | Edges.Left : (above ? Edges.Top : Edges.Bottom) | Edges.Left
    anchor.adjustment: PopupAdjustment.Slide | PopupAdjustment.Flip

    implicitWidth: contentWidth + pad * 2
    implicitHeight: contentHeight + headerHeight + pad * 2 + 2 * Skin.px(5) + 1
    color: "transparent"
    visible: false
    grabFocus: true

    onVisibleChanged: {
        if (visible && PopupManager.active !== root) {
            if (PopupManager.active)
                PopupManager.close(PopupManager.active);
            PopupManager.active = root;
        }
        if (!visible && PopupManager.active === root)
            PopupManager.active = null;
    }

    BackgroundEffect.blurRegion: Skin.mac
        ? (GoldenGate.blurOn ? blurRegion : null)
        : Config.appearance.blur ? blurRegion : null
    Region {
        id: blurRegion
        item: panel
        radius: Skin.mac ? Skin.cardRadius : 0
    }

    SkinCard {
        id: panel
        anchors.fill: parent
        padding: root.pad
        pixelColor: Theme.panel
        radius: Skin.cardRadius
        focus: true
        Keys.onEscapePressed: PopupManager.close(root)

        Column {
            anchors.fill: parent
            spacing: Skin.px(5)

            Rectangle {
                width: parent.width
                height: root.headerHeight
                radius: Skin.radius
                color: Skin.surfaceAlt
                border.width: 1
                border.color: Skin.separator

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: Skin.px(7)
                    anchors.rightMargin: Skin.px(4)
                    spacing: Skin.px(6)

                    GlowShield {
                        id: headerShield
                        anchors.verticalCenter: parent.verticalCenter
                        iconPixel: Skin.px(1)
                        tint: Skin.accent
                    }

                    PxText {
                        id: headerTitle
                        width: Math.max(0, parent.width - headerShield.width - headerClose.implicitWidth - Skin.px(18))
                        text: root.displayTitle
                        kind: "title"
                        color: Skin.text
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                    }

                    PxButton {
                        id: headerClose
                        compact: true
                        flat: true
                        hpad: 0
                        text: "×"
                        onClicked: PopupManager.close(root)
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Skin.separator
            }

            Item {
                id: holder
                width: root.contentWidth
                height: root.contentHeight
            }
        }
    }

    RightClickGuard {}
}
