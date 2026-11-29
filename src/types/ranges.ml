type t = List of int list | Range of int * int

let pp ppf = function
  | List l -> Format.fprintf ppf "%a" Fmt.(list ~sep:(any ",") int) l
  | Range (a, b) -> Format.fprintf ppf "%d..%d" a b

let to_list = function
  | Range (a, b) -> List.init (b - a + 1) (( + ) a)
  | List l -> l
