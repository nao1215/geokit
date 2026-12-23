//// Geohash encoding and decoding. A geohash names a rectangular cell
//// with a string over the alphabet `0123456789bcdefghjkmnpqrstuvwxyz`.
//// Each character adds 5 bits, alternating between longitude and
//// latitude, so a longer hash names a smaller cell inside the shorter
//// one. Decoding ignores the case of ASCII letters.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string

import geokit.{type BoundingBox, type LatLng, BoundingBox}

const base32_alphabet: String = "0123456789bcdefghjkmnpqrstuvwxyz"

/// The reason a geohash operation failed.
pub type GeohashError {
  /// The precision was outside [1, 12].
  PrecisionOutOfRange(precision: Int)
  /// The hash was the empty string.
  EmptyHash
  /// A character outside the geohash alphabet, at a 0-based position.
  InvalidCharacter(character: String, position: Int)
  /// A step north of the northernmost row or south of the southernmost
  /// row was asked for.
  NoNeighborBeyondPole
}

/// A direction for [`neighbor`](#neighbor).
pub type Direction {
  North
  South
  East
  West
  NorthEast
  NorthWest
  SouthEast
  SouthWest
}

/// The eight cells around a geohash cell, as returned by
/// [`neighbors`](#neighbors).
pub type Neighbors {
  Neighbors(
    north: String,
    south: String,
    east: String,
    west: String,
    north_east: String,
    north_west: String,
    south_east: String,
    south_west: String,
  )
}

// --- Encode --------------------------------------------------------------

/// Returns the geohash of the cell that contains `point`. `precision` is
/// the number of characters, in [1, 12]. A point exactly on a cell edge
/// belongs to the cell to its north or east.
///
/// ## Examples
///
/// ```gleam
/// let tokyo = geokit.wrap_lat_lng(latitude: 35.6812, longitude: 139.7671)
/// encode(tokyo, precision: 8)
/// // -> Ok("xn76urx6")
/// ```
///
/// ```gleam
/// encode(tokyo, precision: 13)
/// // -> Error(PrecisionOutOfRange(precision: 13))
/// ```
pub fn encode(
  point: LatLng,
  precision precision: Int,
) -> Result(String, GeohashError) {
  use <- bool.guard(
    when: precision < 1 || precision > 12,
    return: Error(PrecisionOutOfRange(precision: precision)),
  )
  let bits =
    encode_bits(
      current: #(geokit.longitude(point), #(-180.0, 180.0)),
      other: #(geokit.latitude(point), #(-90.0, 90.0)),
      remaining: precision * 5,
      acc: [],
    )
  Ok(bits_to_base32(list.reverse(bits), ""))
}

// Bits alternate between the axes, longitude first: each step bisects
// `current` (a coordinate and its interval) and then swaps the axes.
fn encode_bits(
  current current: #(Float, #(Float, Float)),
  other other: #(Float, #(Float, Float)),
  remaining remaining: Int,
  acc acc: List(Int),
) -> List(Int) {
  case remaining {
    0 -> acc
    _ -> {
      let #(value, #(min, max)) = current
      // The midpoint belongs to the upper half.
      let bit = case value >=. { min +. max } /. 2.0 {
        True -> 1
        False -> 0
      }
      encode_bits(
        current: other,
        other: #(value, halve(bit: bit, range: #(min, max))),
        remaining: remaining - 1,
        acc: [bit, ..acc],
      )
    }
  }
}

// The upper half of `range` for bit 1, the lower half for bit 0.
fn halve(bit bit: Int, range range: #(Float, Float)) -> #(Float, Float) {
  let #(min, max) = range
  let mid = { min +. max } /. 2.0
  case bit {
    1 -> #(mid, max)
    _ -> #(min, mid)
  }
}

fn bits_to_base32(bits: List(Int), acc: String) -> String {
  case bits {
    [b0, b1, b2, b3, b4, ..rest] -> {
      let value = b0 * 16 + b1 * 8 + b2 * 4 + b3 * 2 + b4
      bits_to_base32(rest, acc <> string.slice(base32_alphabet, value, 1))
    }
    _ -> acc
  }
}

// --- Decode --------------------------------------------------------------

/// Returns the center of the cell named by `hash`.
///
/// ## Examples
///
/// ```gleam
/// decode("xn76urx6")
/// |> result.map(fn(center) {
///   #(geokit.latitude(center), geokit.longitude(center))
/// })
/// // -> Ok(#(35.68127632141113, 139.76720809936523))
/// ```
///
/// ```gleam
/// decode("XN7A")
/// // -> Error(InvalidCharacter(character: "A", position: 3))
/// ```
pub fn decode(hash: String) -> Result(LatLng, GeohashError) {
  use cell <- result.map(decode_bounds(hash))
  let BoundingBox(south_west:, north_east:) = cell
  let latitude =
    { geokit.latitude(south_west) +. geokit.latitude(north_east) } /. 2.0
  let longitude =
    { geokit.longitude(south_west) +. geokit.longitude(north_east) } /. 2.0
  geokit.wrap_lat_lng(latitude:, longitude:)
}

/// Returns the cell named by `hash`.
///
/// ## Examples
///
/// ```gleam
/// decode_bounds("xn")
/// |> result.map(fn(cell) {
///   #(geokit.latitude(cell.south_west), geokit.longitude(cell.north_east))
/// })
/// // -> Ok(#(33.75, 146.25))
/// ```
///
/// ```gleam
/// decode_bounds("")
/// // -> Error(EmptyHash)
/// ```
pub fn decode_bounds(hash: String) -> Result(BoundingBox, GeohashError) {
  use <- bool.guard(when: hash == "", return: Error(EmptyHash))
  use bits <- result.try(hash_to_bits(hash))
  let #(last_axis, other_axis) =
    decode_bits(bits: list.reverse(bits), current: #(-180.0, 180.0), other: #(
      -90.0,
      90.0,
    ))
  // Each character is 5 bits, so an even-length hash has an even number
  // of bits and the axes end where they started (longitude current).
  let #(#(lng_min, lng_max), #(lat_min, lat_max)) = case
    string.length(hash) % 2
  {
    0 -> #(last_axis, other_axis)
    _ -> #(other_axis, last_axis)
  }
  Ok(BoundingBox(
    south_west: geokit.wrap_lat_lng(latitude: lat_min, longitude: lng_min),
    north_east: geokit.wrap_lat_lng(latitude: lat_max, longitude: lng_max),
  ))
}

// The bits of `hash`, last one first.
fn hash_to_bits(hash: String) -> Result(List(Int), GeohashError) {
  hash_to_bits_loop(remaining: hash, previous: "", position: 0, acc: [])
}

// `previous` is `remaining` with the character before it still in front, or
// empty at the start.
fn hash_to_bits_loop(
  remaining remaining: String,
  previous previous: String,
  position position: Int,
  acc acc: List(Int),
) -> Result(List(Int), GeohashError) {
  case pop_value(remaining) {
    Ok(#(value, rest)) ->
      hash_to_bits_loop(
        remaining: rest,
        previous: remaining,
        position: position + 1,
        acc: [
          value % 2,
          value / 2 % 2,
          value / 4 % 2,
          value / 8 % 2,
          value / 16 % 2,
          ..acc
        ],
      )
    Error(Nil) if remaining == "" -> Ok(acc)
    Error(Nil) -> Error(invalid_character(remaining:, previous:, position:))
  }
}

// The error for the character at the start of `remaining`, which is not in
// the alphabet. A combining mark forms one character with the letter before
// it, so that letter is part of what is reported.
fn invalid_character(
  remaining remaining: String,
  previous previous: String,
  position position: Int,
) -> GeohashError {
  let joined = first_grapheme(previous)
  case string.byte_size(joined) > 1 {
    True -> InvalidCharacter(character: joined, position: position - 1)
    False -> InvalidCharacter(character: first_grapheme(remaining), position:)
  }
}

fn first_grapheme(text: String) -> String {
  use <- bool.guard(when: text == "", return: "")
  case string.pop_grapheme(text) {
    Ok(#(grapheme, _)) -> grapheme
    Error(Nil) -> ""
  }
}

// The value of the first character of `hash` and the rest. Upper-case
// letters are matched one by one because Unicode lowercasing would map other
// characters onto the alphabet, such as KELVIN SIGN (U+212A) onto "k".
fn pop_value(hash: String) -> Result(#(Int, String), Nil) {
  case hash {
    "0" <> rest -> Ok(#(0, rest))
    "1" <> rest -> Ok(#(1, rest))
    "2" <> rest -> Ok(#(2, rest))
    "3" <> rest -> Ok(#(3, rest))
    "4" <> rest -> Ok(#(4, rest))
    "5" <> rest -> Ok(#(5, rest))
    "6" <> rest -> Ok(#(6, rest))
    "7" <> rest -> Ok(#(7, rest))
    "8" <> rest -> Ok(#(8, rest))
    "9" <> rest -> Ok(#(9, rest))
    "b" <> rest | "B" <> rest -> Ok(#(10, rest))
    "c" <> rest | "C" <> rest -> Ok(#(11, rest))
    "d" <> rest | "D" <> rest -> Ok(#(12, rest))
    "e" <> rest | "E" <> rest -> Ok(#(13, rest))
    "f" <> rest | "F" <> rest -> Ok(#(14, rest))
    "g" <> rest | "G" <> rest -> Ok(#(15, rest))
    "h" <> rest | "H" <> rest -> Ok(#(16, rest))
    "j" <> rest | "J" <> rest -> Ok(#(17, rest))
    "k" <> rest | "K" <> rest -> Ok(#(18, rest))
    "m" <> rest | "M" <> rest -> Ok(#(19, rest))
    "n" <> rest | "N" <> rest -> Ok(#(20, rest))
    "p" <> rest | "P" <> rest -> Ok(#(21, rest))
    "q" <> rest | "Q" <> rest -> Ok(#(22, rest))
    "r" <> rest | "R" <> rest -> Ok(#(23, rest))
    "s" <> rest | "S" <> rest -> Ok(#(24, rest))
    "t" <> rest | "T" <> rest -> Ok(#(25, rest))
    "u" <> rest | "U" <> rest -> Ok(#(26, rest))
    "v" <> rest | "V" <> rest -> Ok(#(27, rest))
    "w" <> rest | "W" <> rest -> Ok(#(28, rest))
    "x" <> rest | "X" <> rest -> Ok(#(29, rest))
    "y" <> rest | "Y" <> rest -> Ok(#(30, rest))
    "z" <> rest | "Z" <> rest -> Ok(#(31, rest))
    _ -> Error(Nil)
  }
}

// The decoding counterpart of `encode_bits`: each bit halves the
// interval of `current`, then the axes swap.
fn decode_bits(
  bits bits: List(Int),
  current current: #(Float, Float),
  other other: #(Float, Float),
) -> #(#(Float, Float), #(Float, Float)) {
  case bits {
    [] -> #(current, other)
    [bit, ..rest] ->
      decode_bits(
        bits: rest,
        current: other,
        other: halve(bit: bit, range: current),
      )
  }
}

// --- Neighbors -----------------------------------------------------------

/// Returns the cell next to `hash` in the given direction, at the same
/// precision. East and west wrap across the antimeridian. Returns
/// `Error(NoNeighborBeyondPole)` for a step past a pole, and
/// `Error(EmptyHash)` or `Error(InvalidCharacter(..))` for a bad hash.
///
/// ## Examples
///
/// ```gleam
/// neighbor("xn76urx6", toward: North)
/// // -> Ok("xn76urx7")
/// ```
///
/// ```gleam
/// neighbor("b", toward: North)
/// // -> Error(NoNeighborBeyondPole)
/// ```
pub fn neighbor(
  hash: String,
  toward direction: Direction,
) -> Result(String, GeohashError) {
  use <- bool.guard(when: hash == "", return: Error(EmptyHash))
  use _ <- result.try(hash_to_bits(hash))
  // Every character is now in the alphabet or its ASCII upper case.
  let reversed = string.lowercase(hash) |> string.to_graphemes |> list.reverse
  case direction {
    North -> step(reversed, toward: ToNorth)
    South -> step(reversed, toward: ToSouth)
    East -> step(reversed, toward: ToEast)
    West -> step(reversed, toward: ToWest)
    NorthEast -> two_steps(reversed, first: ToNorth, second: ToEast)
    NorthWest -> two_steps(reversed, first: ToNorth, second: ToWest)
    SouthEast -> two_steps(reversed, first: ToSouth, second: ToEast)
    SouthWest -> two_steps(reversed, first: ToSouth, second: ToWest)
  }
  |> result.map(fn(moved) { string.concat(list.reverse(moved)) })
}

/// Returns the eight cells around `hash`. A cell in the northernmost or
/// southernmost row has no cell on one side, so the result is
/// `Error(NoNeighborBeyondPole)` there. Use [`neighbor`](#neighbor) to
/// get the cells that do exist.
///
/// ## Examples
///
/// ```gleam
/// neighbors("xn76urx6") |> result.map(fn(cells) { cells.east })
/// // -> Ok("xn76urxd")
/// ```
///
/// ```gleam
/// neighbors("b")
/// // -> Error(NoNeighborBeyondPole)
/// ```
pub fn neighbors(hash: String) -> Result(Neighbors, GeohashError) {
  use north <- result.try(neighbor(hash, toward: North))
  use south <- result.try(neighbor(hash, toward: South))
  use east <- result.try(neighbor(hash, toward: East))
  use west <- result.try(neighbor(hash, toward: West))
  use north_east <- result.try(neighbor(hash, toward: NorthEast))
  use north_west <- result.try(neighbor(hash, toward: NorthWest))
  use south_east <- result.try(neighbor(hash, toward: SouthEast))
  use south_west <- result.try(neighbor(hash, toward: SouthWest))
  Ok(Neighbors(
    north:,
    south:,
    east:,
    west:,
    north_east:,
    north_west:,
    south_east:,
    south_west:,
  ))
}

// The four directions the adjacency tables cover. Diagonals are two
// steps.
type Cardinal {
  ToNorth
  ToSouth
  ToEast
  ToWest
}

fn two_steps(
  reversed: List(String),
  first first: Cardinal,
  second second: Cardinal,
) -> Result(List(String), GeohashError) {
  use partial <- result.try(step(reversed, toward: first))
  step(partial, toward: second)
}

// `reversed` holds the characters of a hash, last one first, lower-case and
// all in the alphabet. So does the result.
fn step(
  reversed: List(String),
  toward toward: Cardinal,
) -> Result(List(String), GeohashError) {
  // Per the Niemeyer adjacency algorithm the lookup table is keyed by
  // `length % 2`: an even-length hash uses the "even" tables, an odd one
  // the "odd" tables.
  let is_even = list.length(reversed) % 2 == 0
  step_loop(reversed, toward:, is_even:, moved: [])
}

// Moves the last character and, while it lies on the border of its parent
// cell, the parent too. `moved` holds the new characters in hash order.
fn step_loop(
  remaining: List(String),
  toward toward: Cardinal,
  is_even is_even: Bool,
  moved moved: List(String),
) -> Result(List(String), GeohashError) {
  case remaining, toward {
    // Crossing the antimeridian: the top-level cell wraps around.
    [], ToEast | [], ToWest -> Ok(list.reverse(moved))
    // Crossing a pole has no neighbor.
    [], ToNorth | [], ToSouth -> Error(NoNeighborBeyondPole)
    [last, ..parent], _ -> {
      let #(lookup, border) = tables(toward:, is_even:)
      let moved = [move(last, lookup:), ..moved]
      case string.contains(border, last) {
        True -> step_loop(parent, toward:, is_even: !is_even, moved:)
        False -> Ok(list.append(list.reverse(moved), parent))
      }
    }
  }
}

// The Niemeyer adjacency tables are keyed *by position within the neighbor
// string*: find the position of `character` in the neighbor table, and that
// position indexes the base32 alphabet to give the new character. (Not: find
// the base32 index of `character` and look up that position in the neighbor
// table, which is the easy mistake.)
fn move(character: String, lookup lookup: String) -> String {
  case string.split_once(lookup, character) {
    Ok(#(before, _)) ->
      string.slice(base32_alphabet, string.byte_size(before), 1)
    // Every table holds the whole alphabet.
    Error(Nil) -> character
  }
}

// Adjacency tables (Niemeyer): `#(neighbor, border)` for a direction
// and the parity of the hash length. `border` lists the characters
// that, as the last character of a hash, lie on the edge of the parent
// cell in that direction; the neighbor is then computed from the
// parent's neighbor.
fn tables(toward toward: Cardinal, is_even is_even: Bool) -> #(String, String) {
  case toward, is_even {
    ToNorth, True -> #("p0r21436x8zb9dcf5h7kjnmqesgutwvy", "prxz")
    ToNorth, False -> #("bc01fg45238967deuvhjyznpkmstqrwx", "bcfguvyz")
    ToEast, True -> #("bc01fg45238967deuvhjyznpkmstqrwx", "bcfguvyz")
    ToEast, False -> #("p0r21436x8zb9dcf5h7kjnmqesgutwvy", "prxz")
    ToSouth, True -> #("14365h7k9dcfesgujnmqp0r2twvyx8zb", "028b")
    ToSouth, False -> #("238967debc01fg45kmstqrwxuvhjyznp", "0145hjnp")
    ToWest, True -> #("238967debc01fg45kmstqrwxuvhjyznp", "0145hjnp")
    ToWest, False -> #("14365h7k9dcfesgujnmqp0r2twvyx8zb", "028b")
  }
}
