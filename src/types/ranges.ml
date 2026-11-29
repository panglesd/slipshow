type range = Singleton of int | Range of int * int
type t = range list

let parse_range s =
  match String.split_on_char '.' s with
  | [ i; ""; j ] -> (
      match (int_of_string_opt i, int_of_string_opt j) with
      | Some i, Some j when i <= j -> Ok (Range (i, j))
      | Some _, Some _ -> Error "In P1..P2 P1 has to be smaller than P2"
      | _ -> Error "Could not match with INT or INT..INT")
  | _ -> Error "Could not match with INT or INT..INT"

let docv = "INT..INT or INT"

let pp_range ppf = function
  | Singleton n -> Format.fprintf ppf "%d" n
  | Range (i, j) -> Format.fprintf ppf "%d..%d" i j

let pp ppf = Format.fprintf ppf "%a" Fmt.(list ~sep:(any ",") pp_range)

let range_to_list = function
  | Range (a, b) -> List.init (b - a + 1) (( + ) a)
  | Singleton l -> [ l ]

let to_list = List.concat_map range_to_list
