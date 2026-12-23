//// Long hashes on JavaScript. `neighbor` used to overflow the stack when
//// every cell on the way up lies on the border of its parent, and the walk
//// over the characters used to copy the rest of the hash for each of them.

import gleam/list
import gleam/string

import geokit
import geokit/geohash.{
  East, InvalidCharacter, NoNeighborBeyondPole, North, NorthEast, NorthWest,
  South, SouthEast, SouthWest, West,
}

fn pairs(pair: String) -> String {
  string.repeat(pair, times: 50_000)
}

pub fn neighbor_of_a_long_north_east_corner_test() -> Nil {
  let hash = "s" <> pairs("zz")
  let most = string.repeat("z", times: 99_999)
  list.each(
    [
      #(North, "u" <> pairs("bp")),
      #(East, "t" <> pairs("pb")),
      #(South, "s" <> most <> "x"),
      #(West, "s" <> most <> "y"),
      #(SouthWest, "s" <> most <> "w"),
      #(NorthEast, "v" <> pairs("00")),
      #(NorthWest, "u" <> string.repeat("bp", times: 49_999) <> "bn"),
      #(SouthEast, "t" <> string.repeat("pb", times: 49_999) <> "p8"),
    ],
    fn(expected) {
      let #(direction, neighbor) = expected
      assert geohash.neighbor(hash, toward: direction) == Ok(neighbor)
    },
  )
}

pub fn neighbor_of_a_long_south_west_corner_test() -> Nil {
  let hash = "s" <> pairs("00")
  let most = string.repeat("0", times: 99_999)
  list.each(
    [
      #(South, "k" <> pairs("pb")),
      #(West, "e" <> pairs("bp")),
      #(North, "s" <> most <> "2"),
      #(East, "s" <> most <> "1"),
      #(NorthEast, "s" <> most <> "3"),
      #(SouthWest, "7" <> pairs("zz")),
      #(SouthEast, "k" <> string.repeat("pb", times: 49_999) <> "pc"),
      #(NorthWest, "e" <> string.repeat("bp", times: 49_999) <> "br"),
    ],
    fn(expected) {
      let #(direction, neighbor) = expected
      assert geohash.neighbor(hash, toward: direction) == Ok(neighbor)
    },
  )
}

pub fn neighbors_of_a_long_hash_test() -> Nil {
  let corner = string.repeat("z", times: 20_000)
  let assert Ok(cells) = geohash.neighbors("s" <> corner)
  assert cells.north_east == "v" <> string.repeat("0", times: 20_000)
  assert geohash.neighbors(corner) == Error(NoNeighborBeyondPole)
}

pub fn long_hash_wraps_or_ends_at_the_pole_test() -> Nil {
  let hash = pairs("zz")
  assert geohash.neighbor(hash, toward: East) == Ok(pairs("bp"))
  assert geohash.neighbor(hash, toward: North) == Error(NoNeighborBeyondPole)
}

pub fn decode_a_long_hash_test() -> Nil {
  let hash = string.repeat("z", times: 200_000)
  let assert Ok(cell) = geohash.decode_bounds(hash)
  assert geokit.latitude(cell.north_east) == 90.0
  assert geokit.longitude(cell.north_east) == 180.0
  assert geohash.decode(hash) == geohash.decode(string.repeat("z", times: 200))
}

pub fn long_hash_invalid_at_the_end_test() -> Nil {
  let hash = string.repeat("z", times: 199_999) <> "a"
  let error = InvalidCharacter(character: "a", position: 199_999)
  assert geohash.decode(hash) == Error(error)
  assert geohash.decode_bounds(hash) == Error(error)
  assert geohash.neighbor(hash, toward: North) == Error(error)
}

pub fn long_hash_invalid_at_the_start_test() -> Nil {
  let hash = "a" <> string.repeat("z", times: 199_999)
  let error = InvalidCharacter(character: "a", position: 0)
  assert geohash.decode(hash) == Error(error)
  assert geohash.decode_bounds(hash) == Error(error)
  assert geohash.neighbor(hash, toward: North) == Error(error)
}

// A combining mark joins the letter before it, so the pair is reported.
pub fn character_with_a_combining_mark_test() -> Nil {
  list.each(
    [
      #("b\u{0301}", "b\u{0301}", 0),
      #("xnB\u{0301}7", "B\u{0301}", 2),
      #("xn\r\n", "\r\n", 2),
      #("xn7\u{1F1EF}\u{1F1F5}z", "\u{1F1EF}\u{1F1F5}", 3),
    ],
    fn(expected) {
      let #(hash, character, position) = expected
      let error = InvalidCharacter(character:, position:)
      assert geohash.decode(hash) == Error(error)
      assert geohash.neighbor(hash, toward: North) == Error(error)
    },
  )
}
