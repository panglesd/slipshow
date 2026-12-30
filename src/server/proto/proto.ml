type 'a versionned = { content : 'a; version : string } [@@deriving yojson]

let encode to_yojson x = Yojson.Safe.to_string (to_yojson x)

let decode of_yojson s =
  match Yojson.Safe.from_string s with
  | json -> Result.to_option (of_yojson json)
  | exception Yojson.Json_error _ -> None

module Client_to_server = struct
  type t =
    | Ping
    | UpdateFrom of string
    | Save_drawing of string * string (* path * content *)
    | Save_gui_position of { id : Common_types.gui_id; coord : string }
    | GotoLoc of Common_types.gui_id
  [@@deriving yojson]

  let to_string = encode to_yojson
  let of_string = decode of_yojson
end

module Server_to_client = struct
  type movement = Forward | Backward [@@deriving yojson]
  type control = Movement of movement [@@deriving yojson]

  type t =
    | Pong
    | Update of (Slipshow.delayed * string) versionned
    | Control of control
    | Saved of string
    | Notify of string
    | Replace of Common_types.gui_id option
  [@@deriving yojson]

  let to_string = encode to_yojson
  let of_string = decode of_yojson
end
