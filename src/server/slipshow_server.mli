type root = Server_types.root = {
  units : Slipshow.Ast.units;
  diagnostics : Diagnosis.t list;
  condition : Proto.Server_to_client.t Lwt_condition.t;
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
    can_gui:bool ->
    to_lsp_server:(Proto.Client_to_server.t -> root -> unit) ->
    roots ->
    (int * unit Lwt.t, string list) result Lwt.t
end

val url_host : string -> string
