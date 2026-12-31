import Foundation

/// MacVic's Top 25: what to look out in the loft. It's a guide, not a
/// shop: each lights up when your own copy of it is in the library.
struct Classic: Identifiable, Hashable {
    let rank: Int
    let title: String
    let year: Int
    let publisher: String
    let genre: String
    let blurb: String
    let hue: Double
    var id: Int { rank }

    static func matching(title: String) -> Classic? {
        let plain = { (s: String) in s.lowercased().replacingOccurrences(of: #"\((side|disc|disk|tape|part).*"#, with: "", options: .regularExpression).replacingOccurrences(of: "^the ", with: "", options: .regularExpression).filter { $0.isLetter || $0.isNumber } }
        let t = plain(title)
        return all.first { plain($0.title) == t }
    }

    static let all: [Classic] = [
        .init(rank: 1, title: "Sword of Fargoal", year: 1982, publisher: "Epyx", genre: "Role-playing", blurb: "Jeff McCord’s dungeon, dug afresh every time you play, and no two the same. Bring 16K more.", hue: 0.08),
        .init(rank: 2, title: "Gridrunner", year: 1982, publisher: "Llamasoft", genre: "Shoot ’em up", blurb: "Jeff Minter’s centipede on a grid, with lasers coming in from the sides. Fast, bright and without a wasted byte.", hue: 0.36),
        .init(rank: 3, title: "Omega Race", year: 1982, publisher: "Commodore", genre: "Shoot ’em up", blurb: "Round and round the scoreboard, bouncing off the walls. Better still with paddles.", hue: 0.55),
        .init(rank: 4, title: "Jelly Monsters", year: 1981, publisher: "Commodore", genre: "Maze", blurb: "HAL Laboratory’s Pac-Man in all but name. Atari’s lawyers noticed.", hue: 0.15),
        .init(rank: 5, title: "Metagalactic Llamas Battle at the Edge of Time", year: 1983, publisher: "Llamasoft", genre: "Shoot ’em up", blurb: "Bounce your shots off a force field at spiders that mustn’t reach the ground. It’s exactly as sensible as it sounds.", hue: 0.86),
        .init(rank: 6, title: "Jupiter Lander", year: 1981, publisher: "Commodore", genre: "Arcade", blurb: "Down gently, with three pads to choose from and never quite enough fuel for the good one.", hue: 0.07),
        .init(rank: 7, title: "Radar Rat Race", year: 1981, publisher: "Commodore", genre: "Maze", blurb: "Cheese, cats, and a tune that you’ll be humming in the bath. You see a little of the maze, and the radar sees the rest.", hue: 0.95),
        .init(rank: 8, title: "Choplifter", year: 1982, publisher: "Creative Software", genre: "Rescue", blurb: "Land, fill the helicopter with hostages, and get home. Try not to land on them.", hue: 0.62),
        .init(rank: 9, title: "Gorf", year: 1982, publisher: "Commodore", genre: "Shoot ’em up", blurb: "Several games in one cartridge, each with its own way to lose, as in the arcade.", hue: 0.78),
        .init(rank: 10, title: "The Perils of Willy", year: 1984, publisher: "Software Projects", genre: "Platform", blurb: "Miner Willy’s walk home, and the Vic’s own: he never took this one anywhere else.", hue: 0.3),
        .init(rank: 11, title: "Demon Attack", year: 1983, publisher: "Imagic", genre: "Shoot ’em up", blurb: "Things with wings, in wave after wave, that split in two when you shoot them.", hue: 0.9),
        .init(rank: 12, title: "Matrix", year: 1983, publisher: "Llamasoft", genre: "Shoot ’em up", blurb: "The grid again, with camels. In America it was sold as Attack of the Mutant Camels, which is another game altogether.", hue: 0.42),
        .init(rank: 13, title: "Adventureland", year: 1981, publisher: "Commodore", genre: "Adventure", blurb: "Scott Adams’s first, on a cartridge: two words at a time, thirteen treasures, and mind the bees.", hue: 0.33),
        .init(rank: 14, title: "Donkey Kong", year: 1983, publisher: "Atarisoft", genre: "Platform", blurb: "Barrels, ladders, and an ape who isn’t listening. A very good likeness.", hue: 0.02),
        .init(rank: 15, title: "Serpentine", year: 1982, publisher: "Creative Software", genre: "Maze", blurb: "Snakes in a maze, biting each other’s tails off. Yours had better be the longest.", hue: 0.28),
        .init(rank: 16, title: "Robotron: 2084", year: 1983, publisher: "Atarisoft", genre: "Shoot ’em up", blurb: "Everything on the screen wants you, from every side, at once.", hue: 0.7),
        .init(rank: 17, title: "Arcadia", year: 1982, publisher: "Imagine", genre: "Shoot ’em up", blurb: "The game that Imagine was built on. Each wave has its own trick, and there’s never quite time to learn it.", hue: 0.58),
        .init(rank: 18, title: "The Count", year: 1981, publisher: "Commodore", genre: "Adventure", blurb: "Three days in Dracula’s castle, two words at a time, and an early night isn’t a good idea.", hue: 0.98),
        .init(rank: 19, title: "Atlantis", year: 1983, publisher: "Imagic", genre: "Shoot ’em up", blurb: "Three guns to defend a city that everybody knows is going to sink.", hue: 0.52),
        .init(rank: 20, title: "Shamus", year: 1983, publisher: "Human Engineered Software", genre: "Maze", blurb: "Rooms full of robots, locked doors, and the Shadow, who comes for anyone who dawdles.", hue: 0.74),
        .init(rank: 21, title: "Astroblitz", year: 1982, publisher: "Creative Software", genre: "Shoot ’em up", blurb: "A sideways shooter that moves as if nobody had told it which computer it was on.", hue: 0.66),
        .init(rank: 22, title: "Laser Zone", year: 1983, publisher: "Llamasoft", genre: "Shoot ’em up", blurb: "Two guns, on two sides of the screen, and one joystick. You’ll shoot yourself.", hue: 0.47),
        .init(rank: 23, title: "Blitz", year: 1982, publisher: "Commodore", genre: "Arcade", blurb: "Flatten the city before you run out of sky. One button, and very hard to stop.", hue: 0.12),
        .init(rank: 24, title: "River Rescue", year: 1982, publisher: "Thorn EMI", genre: "Arcade", blurb: "Up the river by speedboat, past the logs and the crocodiles, to pick up lost explorers.", hue: 0.4),
        .init(rank: 25, title: "Hellgate", year: 1984, publisher: "Llamasoft", genre: "Shoot ’em up", blurb: "Guns on all four sides, all of them yours. The last thing Llamasoft did to the Vic, and it’s not a gentle goodbye.", hue: 0.82),
    ]
}
