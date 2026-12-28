import QtQuick
import qs.config
import qs.services
import qs.widgets
import qs.modules.bar

Item {
    id: root

    property var plugin
    property string screenName
    property var barWindow
    property int hpad: -1
    property bool barInk: false
    readonly property bool mac: Skin.mac
    readonly property bool barOpen: pop.visible
    readonly property string icon: "shield"
    readonly property string text: ""

    implicitWidth: Skin.px(20)
    implicitHeight: mac ? Skin.px(18) : Skin.px(20)

    // Pixel look: a small theme-aware shield. Skin.text automatically follows
    // the active light/dark appearance; the inner fill is blended with Skin.surface.
    Canvas {
        id: shield
        visible: !root.mac
        anchors.centerIn: parent
        width: Skin.px(16)
        height: Skin.px(16)
        renderStrategy: Canvas.Cooperative
        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            ctx.imageSmoothingEnabled = false;
            const outer = ["...###...", "..#####..", ".#######.", ".#######.", ".#######.", ".#######.", "..#####..", "...###...", "....#...."];
            const inner = [".........", "...###...", "..#####..", "..#####..", "..#####..", "...###...", "....#....", ".........", "........."];
            const cellW = width / 9;
            const cellH = height / 9;
            ctx.fillStyle = Skin.text;
            for (let y = 0; y < outer.length; y++) {
                for (let x = 0; x < outer[y].length; x++) {
                    if (outer[y][x] === "#") ctx.fillRect(Math.floor(x * cellW), Math.floor(y * cellH), Math.ceil(cellW), Math.ceil(cellH));
                }
            }
            ctx.fillStyle = Skin.mix(Skin.text, Skin.surface, 0.68);
            for (let y = 0; y < inner.length; y++) {
                for (let x = 0; x < inner[y].length; x++) {
                    if (inner[y][x] === "#") ctx.fillRect(Math.floor(x * cellW), Math.floor(y * cellH), Math.ceil(cellW), Math.ceil(cellH));
                }
            }
        }
        Connections {
            target: Skin
            function onDarkChanged() { shield.requestPaint(); }
            function onAccentChanged() { shield.requestPaint(); }
        }
    }

    // Golden Gate uses a monochrome line glyph, not pixel art.
    MacIcon {
        visible: root.mac
        anchors.centerIn: parent
        name: "shield"
        size: Skin.px(16)
        stroke: 2
        color: Skin.ink(root.screenName)
    }

    MouseArea {
        id: hot
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pop.toggle()
    }

    LazyPopup {
        id: pop
        panelId: "glow"
        anchorItem: root
        warm: hot.containsMouse
        BarPopup {
            panelId: "glow"
            anchorItem: root
            above: BarLayout.bottom && !root.mac
            title: Skin.title("glow")
            icon: "shield"
            contentWidth: Skin.px(250)
            contentHeight: Skin.px(116)
            Column {
                anchors.fill: parent
                spacing: Skin.px(8)
                PxText {
                    text: I18n.t("Glow ещё настраивается", "Glow is being set up")
                    kind: "title"
                }
                PxText {
                    width: parent.width
                    text: I18n.t(
                        "Панель подключится к системному демону после реализации IPC.",
                        "The panel will connect to the system daemon once IPC is implemented."
                    )
                    color: Skin.textDim
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
