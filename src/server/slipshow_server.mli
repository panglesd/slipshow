type to_server = Server_types.to_server =
  | Update
  | Control of Proto.Server_to_client.control
  | ActivateGUI of Common_types.gui_id
  | DeActivateGUI
  | Notify of string

type root = Server_types.root = {
  units : Slipshow.Ast.units;
  diagnostics : Diagnosis.t list;
  condition : to_server Lwt_condition.t;
  version : string;
}

type roots = Server_types.roots

val do_serve :
  ports:Common_types.Ranges.t ->
  interface:string ->
  Fpath.t ->
  (unit ->
  ( (Slipshow.Ast.units * Diagnosis.t list) * Fpath.set,
    [ `Msg of string ] )
  result) ->
  (unit, [ `Msg of string ]) result Lwt.t

val do_watch :
  Fpath.t -> (unit -> (Fpath.Set.t, [ `Msg of string ]) result) -> unit

module Server : sig
  val do_serve :
    interface:string ->
    ports:int list ->
    to_lsp_server:(Proto.Client_to_server.t -> root -> unit) option ->
    roots ->
    (int * unit Lwt.t, Unix.error list) result Lwt.t
end

val url_host : string -> string
