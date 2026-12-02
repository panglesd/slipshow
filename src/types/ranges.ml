type range = Singleton of int | Range of int * int
type t = range list

let parse_range s =
  let error = Error "Could not match with INT or INT..INT" in
  match String.split_on_char '.' s with
  | [ i; ""; j ] -> (
      match (int_of_string_opt i, int_of_string_opt j) with
      | Some i, Some j when i <= j -> Ok (Range (i, j))
      | Some _, Some _ ->
          Error "In START..END, START has to be smaller than (or equal to) END"
      | _ -> error)
  | [ i ] -> (
      match int_of_string_opt i with Some i -> Ok (Singleton i) | _ -> error)
  | _ -> error

let docv = "INT..INT or INT"
let docvl = docv ^ "[,…]"

let pp_range ppf = function
  | Singleton n -> Format.fprintf ppf "%d" n
  | Range (i, j) -> Format.fprintf ppf "%d..%d" i j

let pp ppf = Format.fprintf ppf "%a" Fmt.(list ~sep:(any ",") pp_range)

let range_to_list = function
  | Range (a, b) -> List.init (b - a + 1) (( + ) a)
  | Singleton l -> [ l ]

let to_list = List.concat_map range_to_list
