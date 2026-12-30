open Sexplib.Std
module Special_strings = Special_strings
module Ranges = Ranges

type gui_id = Id of string | Loc of { file : string; gui_id : string }
[@@deriving sexp, yojson]
