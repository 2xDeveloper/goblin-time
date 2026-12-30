import Foundation
import simd

// The restaurant map. 1 cell = 1 meter. Cell (x, z) covers world x..x+1, z..z+1; its center is (x+0.5, z+0.5).
// North (z small) = back of the shop (kitchens). South (z large) = street. East (x large) = drive-thru lane.
//
//  legend: ','=outside ground  '.'=floor  '#'=wall  'C'=counter  'D'=entrance door  '='=drive-thru lane
//          'B' = Boba Bar doorway (wall until .bobaBar is bought)   'P' = Party Room doorway (wall until .partyRoom)
//          'E' = Party Room street door (wall until .partyRoom)
//
//  MAIN BUILDING (x=16..33)
//  Kitchen  z=3..7  x=16..33  (prep, 3 ovens, burnt bin, extinguisher, shelf island, box station + drive-thru window
//                              in the east wall at (34,5))
//  Counter  z=8     x=18..29  (tray, 2 registers, 2 cash piles). Staff pass between kitchen and dining at x=16..17.
//  Dining   z=9..19 x=16..29  (queues at x=25 and x=28, six 4-seat tables, trash bin, security post, mop bucket)
//  Rooms    x=31..33: HR room z=9..13 (door (30,11)), Upgrade room z=15..19 (door (30,17))
//  Entrance x=25..26 (z=20).
//  WEST WING (x=3..14), bought later:
//  Boba Bar   z=3..7  (2 boba machines; counter z=8 with the boba pickup facing the party room; doorway to the kitchen
//                      at (15,5..6); staff pass at x=12..14 z=8)
//  Party Room z=9..19 (four 6-seat tables; doorways to the dining room at (15,11..12) and (15,16..17);
//                      its own street door at x=8..9 z=20)
//  Outside: sidewalk z=21..22 (dumpster on the sidewalk at x=20..21), street z>=23, drive-thru lane x=35..37.

struct GridPos: Hashable, Codable {
    var x: Int
    var z: Int
    init(_ x: Int, _ z: Int) { self.x = x; self.z = z }
}

enum CellType: UInt8 { case outside = 0, floor, wall, door, counter, lane, blocked, expansion }
enum Zone: UInt8 { case outside = 0, kitchen, front, room, lane }

/// Who may walk where. Customers stay out of the kitchens and the rooms.
enum WalkRule: UInt8 { case anywhere = 0, customer }

struct StationDef {
    let kind: StationKind
    let cells: [GridPos]      // blocked footprint (can be empty, e.g. pads)
    let stands: [GridPos]     // where a character stands to use it
    let unlock: UnlockID?     // nil = available from the start
    let label: String

    /// Center of the object (cells if any, else stands).
    var center: V2 {
        let src = cells.isEmpty ? stands : cells
        var s = V2.zero
        for g in src { s += V2(Float(g.x) + 0.5, Float(g.z) + 0.5) }
        return s / Float(max(src.count, 1))
    }
}

struct TableDef {
    let cell: GridPos         // first (west-most) cell of the table; use `cells`/`center` for big tables
    let seats: [GridPos]      // walkable cells next to the table; customers sit here facing the table
    let unlock: UnlockID?
    /// Every cell the table covers (long tables are 2-3 cells wide, east-west).
    var cells: [GridPos] { (0..<max(1, width)).map { GridPos(cell.x + $0, cell.z) } }
    var width = 1
    /// Middle of the table top (world XZ).
    var center: V2 { V2(Float(cell.x) + Float(max(1, width)) * 0.5, Float(cell.z) + 0.5) }
    init(cell: GridPos, seats: [GridPos], unlock: UnlockID?, width: Int = 1) {
        self.cell = cell; self.seats = seats; self.unlock = unlock; self.width = width
    }
    /// A long table `w` cells wide with a seat on the north and south side of every cell.
    static func long(_ x: Int, _ z: Int, width w: Int, unlock: UnlockID?) -> TableDef {
        var seats: [GridPos] = []
        for i in 0..<w { seats.append(GridPos(x + i, z - 1)) }
        for i in 0..<w { seats.append(GridPos(x + i, z + 1)) }
        return TableDef(cell: GridPos(x, z), seats: seats, unlock: unlock, width: w)
    }
}

struct PadDef {
    let unlock: UnlockID
    let cell: GridPos
    let cost: Int
    let fromDay: Int          // pad appears from this day on
}

final class Level {
    static let shared = Level()

    static let rows: [String] = [
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z0
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z1
        ",,#################################===,",  // z2  back wall
        ",,#............#..................#===,",  // z3  boba bar | kitchen
        ",,#............#..................#===,",  // z4
        ",,#............B..................#===,",  // z5  boba doorway x15 | drive-thru window x34
        ",,#............B..................#===,",  // z6
        ",,#............#..................#===,",  // z7
        ",,#CCCCCCCCC...#..CCCCCCCCCCCC#####===,",  // z8  boba counter + pass | staff pass x16-17, counter x18-29
        ",,#............#..............#...#===,",  // z9  party room | dining | HR room
        ",,#............#..............#...#===,",  // z10
        ",,#............P..................#===,",  // z11 party doorway | HR door x30
        ",,#............P..............#...#===,",  // z12
        ",,#............#..............#...#===,",  // z13
        ",,#............#..............#####===,",  // z14 wall between rooms
        ",,#............#..............#...#===,",  // z15 | Upgrade room
        ",,#............P..............#...#===,",  // z16 party doorway
        ",,#............P..................#===,",  // z17 party doorway | Upgrade door x30
        ",,#............#..............#...#===,",  // z18
        ",,#............#..............#...#===,",  // z19
        ",,######EE###############DD########===,",  // z20 front wall: party room door x8-9, entrance x25-26
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z21 sidewalk
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z22
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z23 street
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z24
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z25
        ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,===,",  // z26
    ]

    let width: Int
    let height: Int
    private(set) var cells: [CellType]
    private(set) var zones: [Zone]
    let stations: [StationDef]
    let tables: [TableDef]
    let pads: [PadDef]

    // Handy station indices (into `stations`)
    let prep: Int
    let ovens: [Int]
    let shelf: Int
    let tray: Int
    let registers: [Int]          // register i serves queueLines[i]; cash goes to cashPiles[i]
    let cashPiles: [Int]
    let boxer: Int
    let window: Int
    let windowCash: Int
    let bin: Int
    let kitchenBin: Int
    let dumpster: Int
    let extinguisherMount: Int
    let hrPad: Int
    let upgradePad: Int
    let vents: [Int]
    let securityPost: Int
    let mopBucket: Int
    let bobaMachines: [Int]       // Boba Bar: stand at one and boba cups appear in your hands
    let bobaCounter: Int          // staff drop boba here (stand at z=7); customers pick up at `bobaPickup` (z=9)

    /// Customers line up along these (index 0 = front, right at the register).
    let queueLines: [[GridPos]]
    /// Customers who ordered boba wait at these spots in the Party Room to grab their drinks from the boba counter.
    let bobaPickup: [GridPos] = [GridPos(5, 9), GridPos(6, 9), GridPos(7, 9), GridPos(4, 9)]
    /// Where customers appear / leave (outside, on the map).
    let customerSpawns: [V2] = [V2(0.5, 21.5), V2(25.5, 26.5), V2(33.5, 22.5)]
    let entrance: [GridPos] = [GridPos(25, 20), GridPos(26, 20)]
    /// The Party Room's own street door (open once the Party Room is bought).
    let entrance2: [GridPos] = [GridPos(8, 20), GridPos(9, 20)]
    /// Player start spots per role (cook, cashier, janitor, security).
    let roleSpawns: [V2] = [V2(19.5, 5.5), V2(25.5, 7.5), V2(19.5, 12.5), V2(27.5, 17.5)]

    // Named spots (use these instead of hard-coded coordinates)
    /// Inside, just north of the entrance: face south (+z) and throw to yeet someone out the door.
    let throwSpot = V2(25.9, 18.6)
    /// Outside on the sidewalk in front of the entrance: where people run to when leaving.
    let exitPoint = V2(26.0, 22.5)
    /// Inside near the entrance: where customers wait when both lines are full.
    let lobbyWait = V2(26.0, 18.8)
    let inspectorSpawn = V2(25.9, 21.6)
    /// Where hired workers walk in from, and where the manager hangs out when there's nothing to do.
    let hireSpawn = V2(29.5, 11.5)
    let managerHome = V2(27.5, 13.5)

    // Drive-thru lane: cars drive north (toward -z) along x = laneX.
    let laneX: Float = 36.5
    let carSpawnZ: Float = 28.5
    let carExitZ: Float = -3.0
    /// Car stop positions (z of car center). stops[0] = at the window.
    let carStops: [Float] = [5.5, 10.5, 15.5, 20.5]

    /// The building interior (characters thrown outside this rectangle are "out of the shop").
    let interiorMin = V2(3, 3)
    let interiorMax = V2(34, 20)

    /// Expansion walls: solid until the matching unlock is bought.
    let expansionCells: [UnlockID: [GridPos]]
    /// Bumps whenever expansion walls open/close (pathfinders should drop cached paths when it changes).
    private(set) var openVersion = 0
    private var openBits: UInt16 = 0
    private let lock = NSLock()

    private init() {
        let rows = Level.rows
        height = rows.count
        width = rows[0].count
        var cells = [CellType](repeating: .outside, count: width * height)
        var zones = [Zone](repeating: .outside, count: width * height)
        var exp: [UnlockID: [GridPos]] = [:]
        for (z, row) in rows.enumerated() {
            precondition(row.count == width, "level row \(z) has \(row.count) chars")
            for (x, ch) in row.enumerated() {
                let i = z * width + x
                switch ch {
                case "#": cells[i] = .wall
                case ".": cells[i] = .floor
                case "C": cells[i] = .counter
                case "D": cells[i] = .door
                case "=": cells[i] = .lane
                case "B": cells[i] = .expansion; exp[.bobaBar, default: []].append(GridPos(x, z))
                case "P", "E": cells[i] = .expansion; exp[.partyRoom, default: []].append(GridPos(x, z))
                default: cells[i] = .outside
                }
                // zones
                if ch == "=" { zones[i] = .lane }
                else if ch == "," { zones[i] = .outside }
                else if z <= 8 && ch != "E" { zones[i] = .kitchen }    // kitchens, boba bar, passes, doorway B
                else if x >= 30 && z <= 19 && x <= 33 { zones[i] = .room }
                else { zones[i] = .front }                             // dining, party room, doors
            }
        }
        expansionCells = exp

        var st: [StationDef] = []
        func add(_ k: StationKind, _ cells: [GridPos], _ stands: [GridPos], _ unlock: UnlockID? = nil, _ label: String = "") -> Int {
            st.append(StationDef(kind: k, cells: cells, stands: stands, unlock: unlock, label: label)); return st.count - 1
        }
        func g(_ x: Int, _ z: Int) -> GridPos { GridPos(x, z) }
        prep = add(.prep, [g(18, 3)], [g(18, 4)], nil, "DOUGH")
        ovens = [
            add(.oven, [g(21, 3)], [g(21, 4)], nil, "OVEN"),
            add(.oven, [g(23, 3)], [g(23, 4)], .oven2, "OVEN"),
            add(.oven, [g(25, 3)], [g(25, 4)], .oven3, "OVEN"),
        ]
        kitchenBin = add(.kitchenBin, [g(27, 3)], [g(27, 4)], nil, "BURNT")
        extinguisherMount = add(.extinguisherMount, [g(29, 3)], [g(29, 4)], nil, "")
        boxer = add(.boxer, [g(32, 3)], [g(32, 4)], .driveThru, "BOXES")
        window = add(.window, [g(34, 5)], [g(33, 5)], .driveThru, "DRIVE THRU")
        windowCash = add(.windowCash, [g(33, 7)], [g(32, 7)], .driveThru, "")
        shelf = add(.shelf, [g(22, 6), g(23, 6)], [g(22, 5), g(23, 5), g(22, 7), g(23, 7)], nil, "PIZZA")
        tray = add(.tray, [g(24, 8)], [g(24, 7)], nil, "PICKUP")
        registers = [
            add(.register, [g(25, 8)], [g(25, 7)], nil, "ORDER"),
            add(.register, [g(28, 8)], [g(28, 7)], .register2, "ORDER"),
        ]
        cashPiles = [
            add(.cashPile, [g(26, 8)], [g(26, 7)], nil, ""),
            add(.cashPile, [g(29, 8)], [g(29, 7)], .register2, ""),
        ]
        bin = add(.bin, [g(20, 19)], [g(20, 18)], nil, "TRASH")
        dumpster = add(.dumpster, [g(20, 22), g(21, 22)], [g(20, 21), g(21, 21)], nil, "")
        hrPad = add(.hrPad, [], [g(32, 11)], nil, "HR")
        upgradePad = add(.upgradePad, [], [g(32, 17)], nil, "UPGRADE")
        vents = [add(.vent, [], [g(16, 3)], nil, ""), add(.vent, [], [g(29, 19)], nil, ""), add(.vent, [], [g(3, 3)], .bobaBar, "")]
        securityPost = add(.securityPost, [], [g(27, 18)], nil, "")
        mopBucket = add(.mopBucket, [g(24, 19)], [g(24, 18)], nil, "")
        bobaMachines = [
            add(.bobaMachine, [g(5, 3)], [g(5, 4)], .bobaBar, "BOBA"),
            add(.bobaMachine, [g(8, 3)], [g(8, 4)], .bobaBar, "BOBA"),
        ]
        bobaCounter = add(.bobaCounter, [g(6, 8)], [g(6, 7)], .bobaBar, "BOBA PICKUP")
        stations = st

        tables = [
            // Dining room: long 4-seat tables (2 cells wide, 2 chairs on each side)
            .long(17, 11, width: 2, unlock: nil),
            .long(21, 11, width: 2, unlock: nil),
            .long(17, 15, width: 2, unlock: .table3),
            .long(21, 15, width: 2, unlock: .table4),
            .long(17, 18, width: 2, unlock: .table5),
            .long(21, 18, width: 2, unlock: .table6),
            // Party Room: 6-seat tables (3 cells wide), all four come with the room
            .long(4, 12, width: 3, unlock: .partyRoom),
            .long(9, 12, width: 3, unlock: .partyRoom),
            .long(4, 16, width: 3, unlock: .partyRoom),
            .long(9, 16, width: 3, unlock: .partyRoom),
        ]
        pads = [
            PadDef(unlock: .oven2, cell: g(23, 4), cost: 120, fromDay: 1),
            PadDef(unlock: .oven3, cell: g(25, 4), cost: 350, fromDay: 2),
            PadDef(unlock: .register2, cell: g(28, 7), cost: 250, fromDay: 2),
            PadDef(unlock: .table3, cell: g(16, 15), cost: 80, fromDay: 1),
            PadDef(unlock: .table4, cell: g(23, 15), cost: 110, fromDay: 1),
            PadDef(unlock: .table5, cell: g(16, 18), cost: 170, fromDay: 2),
            PadDef(unlock: .table6, cell: g(23, 18), cost: 220, fromDay: 3),
            PadDef(unlock: .driveThru, cell: g(33, 5), cost: 200, fromDay: 2),
            PadDef(unlock: .partyRoom, cell: g(16, 12), cost: Tune.partyRoomCost, fromDay: 2),
            PadDef(unlock: .bobaBar, cell: g(16, 6), cost: Tune.bobaBarCost, fromDay: 3),
        ]
        queueLines = [
            (9...15).map { g(25, $0) },
            (9...15).map { g(28, $0) },
        ]

        // Mark object footprints as blocked.
        for s in st { for c in s.cells where cells[c.z * width + c.x] != .wall && cells[c.z * width + c.x] != .counter { cells[c.z * width + c.x] = .blocked } }
        for t in tables { for c in t.cells { cells[c.z * width + c.x] = .blocked } }
        self.cells = cells
        self.zones = zones
    }

    // MARK: - Expansions

    /// Opens/closes expansion walls to match these unlocks (bit per UnlockID raw value, as in GlobalSnap.unlocked).
    /// The host calls it whenever unlocks change; clients call it for every snapshot. Cheap when nothing changed.
    func setUnlocked(_ bits: UInt16) {
        lock.lock(); defer { lock.unlock() }
        guard bits != openBits else { return }
        openBits = bits
        for (u, list) in expansionCells {
            let open = bits & (1 << UInt16(u.rawValue)) != 0
            for c in list {
                let i = c.z * width + c.x
                let isStreetDoor = c.z == 20
                cells[i] = open ? (isStreetDoor ? .door : .floor) : .expansion
            }
        }
        openVersion &+= 1
    }
    func setUnlocked(_ set: Set<UnlockID>) {
        var b: UInt16 = 0
        for u in set { b |= 1 << UInt16(u.rawValue) }
        setUnlocked(b)
    }
    func isOpen(_ u: UnlockID) -> Bool { openBits & (1 << UInt16(u.rawValue)) != 0 }
    /// True inside an expansion that hasn't been bought yet (nobody should go there or target things there).
    func isLockedArea(_ p: V2) -> Bool {
        guard p.x < 15, p.x >= 2, p.y >= 2, p.y < 20 else { return false }
        return p.y < 8.5 ? !isOpen(.bobaBar) : !isOpen(.partyRoom)
    }

    // MARK: - Queries

    func inBounds(_ g: GridPos) -> Bool { g.x >= 0 && g.z >= 0 && g.x < width && g.z < height }
    func cell(at p: V2) -> GridPos { GridPos(Int(floor(p.x)), Int(floor(p.y))) }
    func center(_ g: GridPos) -> V2 { V2(Float(g.x) + 0.5, Float(g.z) + 0.5) }
    func type(_ g: GridPos) -> CellType { inBounds(g) ? cells[g.z * width + g.x] : .wall }
    func zone(_ g: GridPos) -> Zone { inBounds(g) ? zones[g.z * width + g.x] : .outside }
    func zone(at p: V2) -> Zone { zone(cell(at: p)) }

    /// Solid for movement collision (walls, counters, furniture, closed expansion walls). Out of bounds counts as solid.
    func isSolid(_ g: GridPos) -> Bool {
        switch type(g) {
        case .wall, .counter, .blocked, .expansion: return true
        default: return false
        }
    }

    func walkable(_ g: GridPos, rule: WalkRule) -> Bool {
        guard inBounds(g), !isSolid(g) else { return false }
        switch rule {
        case .anywhere: return true
        case .customer:
            let t = type(g)
            if t == .lane { return false }
            let z = zone(g)
            return z == .front || z == .outside
        }
    }

    func isInside(_ p: V2) -> Bool {
        p.x >= interiorMin.x && p.x < interiorMax.x && p.y >= interiorMin.y && p.y < interiorMax.y
    }

    func standPos(_ station: Int, _ i: Int = 0) -> V2 {
        let s = stations[station]
        return center(s.stands[min(i, s.stands.count - 1)])
    }

    /// Nearest walkable cell center to p (for things that ended up inside walls or off the grid).
    func nearestWalkable(_ p: V2, rule: WalkRule = .anywhere) -> V2 {
        let c = cell(at: p)
        if walkable(c, rule: rule) { return p }
        var best = p, bestD = Float.greatestFiniteMagnitude
        for r in 1...6 {
            for dz in -r...r { for dx in -r...r where abs(dx) == r || abs(dz) == r {
                let g = GridPos(c.x + dx, c.z + dz)
                if walkable(g, rule: rule) {
                    let d = simd_distance(center(g), p)
                    if d < bestD { bestD = d; best = center(g) }
                }
            } }
            if bestD < .greatestFiniteMagnitude { break }
        }
        return best
    }
}
