import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class CodegenDispatchTests: XCTestCase {
    private func firstChild(_ source: String, of kind: NodeKind? = nil) throws -> Node {
        let doc = try LoomCompiler.compile(source)
        if let kind = kind {
            return try XCTUnwrap(doc.nodes.first(where: { $0.kind == kind }))
        }
        return try XCTUnwrap(doc.nodes.first)
    }

    func testBuiltinNamedMatchesAllCasesAliasesStandardNamesAndMisses() {
        let aliases: [String: Builtin] = [
            "len": .count,
            "string": .str,
            "tr": .l10n,
            "sorted": .sort,
            "reversed": .reverse,
            "where": .filterEq,
            "length": .utf16,
            "colour": .color,
            "hsla": .hsl,
            "substr": .substring,
            "$mergeRecord": .mergeRecord,
            "$removeAt": .removeAt,
            "$entries": .entries
        ]
        let caseNames = Set(Builtin.allCases.map { String(describing: $0) })
        for alias in aliases.keys {
            XCTAssertFalse(caseNames.contains(alias), alias)
        }
        for builtin in Builtin.allCases where !builtin.isInternal {
            let name = String(describing: builtin)
            XCTAssertEqual(Builtin.named(name), builtin, name)
        }
        for (alias, expected) in aliases {
            XCTAssertEqual(Builtin.named(alias), expected, alias)
        }
        for missing in ["", "entries", "unknown", "COUNT", "len ", "colorEffect", "text", "onChange", "fooBar", "$count", "isInternal"] {
            XCTAssertNil(Builtin.named(missing), missing)
        }
    }

    func testEachOpNamedMatchesAllCasesAliasesAndMisses() {
        let names: [String: EachOp] = [
            "map": .map, "filter": .filter, "sum": .sum, "sortBy": .sortBy, "any": .any, "all": .all, "count": .count, "len": .count,
            "find": .find, "first": .find, "findIndex": .findIndex, "minBy": .minBy, "maxBy": .maxBy, "reduce": .reduce, "groupBy": .groupBy
        ]
        XCTAssertEqual(Set(names.values), Set(EachOp.allCases))
        for (name, expected) in names { XCTAssertEqual(EachOp.named(name), expected, name) }
        for missing in ["", "last", "sort", "min", "MAP", "map ", "length"] { XCTAssertNil(EachOp.named(missing), missing) }
    }

    func testOrdinaryShaderEffectColorAndValidationModifiers() throws {
        let ordinary = try firstChild("""
        state taps = 0
        Text("hi")
            .frame(width: 80, height: 24)
            .id("hero")
            .fillWidth()
            .fillHeight()
            .padding(h: 8, v: 4)
            .font(size: 14, weight: "bold")
            .accessibility(label: "greeting")
            .onTap { taps += 1 }
            .margin(top: 2)
            .lineLimit(2)
            .pixelCenter()
            .offset(x: 1, y: 2)
            .textAlign("center")
            .opacity(0.9)
            .clip()
            .pressOpacity(0.5)
            .pressScale(0.95)
        """, of: .text)
        let ordinaryKeys = Set(ordinary.props.map(\.key))
        for key in [PropKey.width, .height, .id, .maxWidth, .maxHeight, .paddingH, .paddingV, .fontSize, .fontWeight, .accessibilityLabel, .onTap, .marginTop, .lineLimit, .pixelCenter, .offsetX, .offsetY, .textAlign, .opacity, .clip, .pressOpacity, .pressScale] {
            XCTAssertTrue(ordinaryKeys.contains(key), String(describing: key))
        }

        for (name, args) in [
            ("colorEffect", "\"tint\", \"#ff0000\""),
            ("distortionEffect", "\"wave\", 1.0"),
            ("layerEffect", "\"glow\", 2.0"),
            ("shader", "\"tint\", \"#00ff00\"")
        ] {
            let shaderNode = try firstChild("Text(\"hi\").\(name)(\(args))", of: .text)
            XCTAssertEqual(shaderNode.props.filter({ $0.key == .shader }).count, 1, name)
        }

        let effectNode = try firstChild("""
        Rect()
            .shadow(radius: 8, x: 1, y: 2)
            .blur(4)
            .cornerRadius(topLeading: 6, curve: "continuous")
            .animation(duration: 0.3)
            .keyframes(duration: 0.5)
            .colorAnimation(duration: 0.2)
            .aboveNatives(true, inScroll: true)
            .crossfade(0.25, hosted: true)
            .counter(count: 5, kerned: true)
            .tint("accent", opacity: 0.5, grey: true)
            .border(light: "#111111", dark: "#eeeeee", opacity: 0.8, top: 1)
            .hitShape("circle")
            .renderingMode("template")
            .bold()
            .italic()
        """, of: .rect)
        let effectKeys = Set(effectNode.props.map(\.key))
        for key in [PropKey.shadowStyle, .blur, .corners, .animation, .keyframes, .colorAnimation, .aboveNatives, .crossfade, .counter, .counterCount, .counterKerned, .tint, .greyTint, .borderSides, .borderColor, .hitShape, .renderingMode, .fontWeight] {
            XCTAssertTrue(effectKeys.contains(key), String(describing: key))
        }
        let plainItalic = try firstChild("Text(\"hi\")", of: .text)
        let withItalic = try firstChild("Text(\"hi\").italic()", of: .text)
        XCTAssertEqual(withItalic.props, plainItalic.props)
        let plainShadow = try firstChild("Rect().shadow(6)", of: .rect)
        XCTAssertTrue(plainShadow.props.contains(where: { $0.key == .shadow }))
        XCTAssertFalse(plainShadow.props.contains(where: { $0.key == .shadowStyle }))
        let emptyShadow = try firstChild("Rect().shadow()", of: .rect)
        XCTAssertFalse(emptyShadow.props.contains(where: { $0.key == .shadowStyle }))
        let plainFill = try firstChild("Rect().fill(\"#ff0000\")", of: .rect)
        XCTAssertTrue(plainFill.props.contains(where: { $0.key == .background && $0.value == .constant("#ff0000") }))
        let labeledFill = try firstChild("Rect().fill(light: \"#111111\", dark: \"#eeeeee\", opacity: 0.5)", of: .rect)
        XCTAssertTrue(labeledFill.props.contains(where: { $0.key == .background }))

        let borderNoColor = try firstChild("Rect().border(top: 1)", of: .rect)
        XCTAssertTrue(borderNoColor.props.contains(where: { $0.key == .borderSides }))
        XCTAssertTrue(borderNoColor.props.contains(where: { $0.key == .borderColor && $0.value == .constant("separator") }))

        let scrollNode = try firstChild("""
        ScrollView {
            Text("hi")
        }
        .contentInsets(top: 10, bottom: 12)
        .scrollerInsets(top: 4)
        """, of: .scroll)
        let scrollKeys = Set(scrollNode.props.map(\.key))
        XCTAssertTrue(scrollKeys.contains(.contentInsets))
        XCTAssertTrue(scrollKeys.contains(.scrollerInsets))

        let secretNode = try firstChild("""
        Text("hi").secretText("code", format: "digits")
        """, of: .text)
        let secretKeys = Set(secretNode.props.map(\.key))
        XCTAssertTrue(secretKeys.contains(.secretText))
        XCTAssertTrue(secretKeys.contains(.secretFormat))

        let pathNode = try firstChild("Rect().stroke(start: 0, end: 0.5)", of: .rect)
        XCTAssertTrue(pathNode.props.contains(where: { $0.key == .stroke }))
        XCTAssertEqual(
            compileErrorMessage("Rect().stroke(\"red\")"),
            "stroke(start:, end:) only trims a Path's stroke; draw the line with .border(color, width), and set caps and joins with .lineCap and .lineJoin"
        )
        XCTAssertEqual(compileErrorMessage("Text(\"x\").onMove {}"), ".onMove applies to a for loop")
        XCTAssertEqual(compileErrorMessage("Text(\"x\").game(\"a\")"), "unknown modifier .game; use Tilemap(\"name\") or Sprite(\"sheet\")")
        XCTAssertEqual(compileErrorMessage("Text(\"x\").hitShape(\"square\")"), "hitShape takes \"circle\" or \"rect\"")
        XCTAssertEqual(compileErrorMessage("Text(\"x\").renderingMode(\"mono\")"), "renderingMode takes \"original\" or \"template\"")
        XCTAssertEqual(compileErrorMessage("Text(\"x\").counter(1)"), "counter() has one behaviour; it takes count:, kerned: and reversed:")
        XCTAssertEqual(compileErrorMessage("Text(\"x\").noSuchMod()"), "unknown modifier .noSuchMod")
        XCTAssertEqual(compileErrorMessage("Rect().shadow(action: { })"), "shadow takes values, not actions")
        XCTAssertEqual(compileErrorMessage("Rect().stroke(start: { })"), "stroke takes values, not actions")
    }

    func testBoldFollowsItsCondition() throws {
        let runtime = try loomRuntime("""
        state tab = 0
        VStack {
            Text("Media").bold(tab == 0)
            Text { Span("Files").bold(tab == 1) }
            Text("Links").bold(false)
            Text("Total").bold()
        }
        """)
        let texts = runtime.root.children
        XCTAssertEqual(texts.map(\.style.font.weight), ["bold", nil, nil, "bold"])
        XCTAssertNil(LoomSpans.parse(texts[1].style.spans).runs.first?.weight)
        runtime.set("tab", .int(1))
        _ = runtime.flush()
        XCTAssertEqual(texts.map(\.style.font.weight), [nil, nil, nil, "bold"])
        XCTAssertEqual(LoomSpans.parse(texts[1].style.spans).runs.first?.weight, "bold")
    }

    func testThreeDViewsInsideAndOutsideScene3D() throws {
        let standaloneSources = [
            "Mesh(.box)",
            "Light(.directional)",
            "Voxels(palette: [\"a\": \"#fff\"], size: [1, 1, 1], data: \"a\")",
            "Terrain(size: [4, 4], height: .flat(0))",
            "Model(\"hero.usdz\")",
            "GlyphGrass(density: 10)",
            "NavGrid(\"nav\", size: [4, 4])",
            "Particles3D(count: 10)",
            "Emitter3D(image: \"spark\")"
        ]
        for snippet in standaloneSources {
            let outside = try LoomCompiler.compile(snippet)
            XCTAssertTrue(outside.nodes.contains(where: { $0.props.contains(where: { $0.key == .node3d }) }), snippet)
            let inside = try LoomCompiler.compile("Scene3D(camera: .perspective) {\n\(snippet)\n}")
            XCTAssertTrue(inside.nodes.contains(where: { $0.kind == .scene3D }), snippet)
            XCTAssertTrue(inside.nodes.contains(where: { $0.props.contains(where: { $0.key == .node3d }) }), snippet)
        }

        let outsideGroup = try firstChild("Group { Text(\"a\") }", of: .group)
        XCTAssertFalse(outsideGroup.props.contains(where: { $0.key == .node3d }))

        let insideGroupDoc = try LoomCompiler.compile("Scene3D(camera: .perspective) { Group { Mesh(.box) } }")
        XCTAssertTrue(insideGroupDoc.nodes.contains(where: { $0.kind == .zstack && $0.props.contains(where: { $0.key == .node3d }) }))

        let insidePanelDoc = try LoomCompiler.compile("Scene3D(camera: .perspective) { Panel3D(.texture) { Text(\"hi\") } }")
        XCTAssertTrue(insidePanelDoc.nodes.contains(where: { $0.props.contains(where: { $0.key == .panel3d }) }))

        XCTAssertEqual(compileErrorMessage("Panel3D(.texture) { Text(\"hi\") }"), "unknown view Panel3D")
        XCTAssertEqual(
            compileErrorMessage("Scene3D(camera: .perspective) { Text(\"hi\") }"),
            "only Mesh, Light, Voxels, Terrain, Model, GlyphGrass, NavGrid, Particles3D, Emitter3D, Sprites3D, Group, Panel3D, for, if and components go inside Scene3D(camera:); Text is not a 3D node"
        )
        XCTAssertEqual(compileErrorMessage("NoSuchView()"), "unknown view NoSuchView")
    }

    func testSpecialViewsDispatchByKind() throws {
        let lazyGrid = try firstChild("LazyGrid(2) { Text(\"a\") }", of: .list)
        XCTAssertTrue(lazyGrid.props.contains(where: { $0.key == .columns }))
        let lazyVGrid = try firstChild("LazyVGrid(minCellWidth: 80) { Text(\"a\") }", of: .list)
        XCTAssertTrue(lazyVGrid.props.contains(where: { $0.key == .minCellWidth }))
        XCTAssertEqual(compileErrorMessage("LazyGrid(.horizontal, columns: 2) { Text(\"a\") }"), "LazyGrid needs columns: or minCellWidth:")
        XCTAssertEqual(compileErrorMessage("LazyVGrid { Text(\"a\") }"), "LazyVGrid needs columns: or minCellWidth:")

        let metalView = try firstChild("MetalView(\"tint\", \"#ff0000\")", of: .rect)
        XCTAssertTrue(metalView.props.contains(where: { $0.key == .shader }))

        let pager = try firstChild("state page = 0\nPager(selection: $page) { Text(\"a\"); Text(\"b\") }", of: .hscroll)
        XCTAssertTrue(pager.props.contains(where: { $0.key == .pager }))
        XCTAssertTrue(pager.props.contains(where: { $0.key == .binding }))

        let hscroll = try firstChild("ScrollView(.horizontal) { Text(\"a\") }", of: .hscroll)
        XCTAssertFalse(hscroll.props.contains(where: { $0.key == .pager }))

        let physics = try firstChild("Physics(gravity: 9.8) { Rect() }", of: .zstack)
        XCTAssertTrue(physics.props.contains(where: { $0.key == .physics }))
        XCTAssertTrue(physics.props.contains(where: { $0.key == .align }))

        let tilemap = try firstChild("""
        tilemap ground(tileset: "tiles.png", tile: [8, 8], columns: 2, legend: ["#": 0], data: "##")
        Tilemap("ground")
        """, of: .rect)
        XCTAssertTrue(tilemap.props.contains(where: { $0.key == .game }))

        let sprite = try firstChild("""
        spritesheet hero(image: "hero.png", frame: [8, 8], columns: 2, clips: ["idle": ["frames": [0]]])
        Sprite("hero")
        """, of: .rect)
        XCTAssertTrue(sprite.props.contains(where: { $0.key == .game }))

        let glassWave = try firstChild("GlassWave(level: 0.5)", of: .glassWave)
        XCTAssertEqual(glassWave.kind, .glassWave)
    }
}
