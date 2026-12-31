(** What is broadcast to the previews of a root. *)
type event =
  | Updated of Proto.Server_to_client.t Lazy.t
      (** The root has changed. Rendering it is expensive, so it is only done if
          a preview forces the value. *)
  | Message of Proto.Server_to_client.t

type root = {
  units : Slipshow.Ast.units;
  diagnostics : Diagnosis.t list;
  condition : event Lwt_condition.t;
  version : string;
}

type roots = (Fpath.t -> root option) * (unit -> Fpath.t list)

let update (root : root) =
  let content =
    Slipshow.delayed_from_units ~has_speaker_view:false root.units
  in
  let warnings = Slipshow.to_grace root.units root.diagnostics in
  let warnings =
    List.map
      (Format.asprintf "%a@.@."
         (Grace_ansi_renderer.pp_diagnostic ?config:None
            ~code_to_string:Diagnosis.to_code))
      warnings
  in
  let warnings = List.map (Ansi.process (Ansi.create ())) warnings in
  let warnings = warnings |> String.concat "" in
  let content =
    { Proto.content = (content, warnings); version = root.version }
  in
  Proto.Server_to_client.Update content

(** Send a message to all previews of a root *)
let broadcast (root : root) msg =
  Lwt_condition.broadcast root.condition (Message msg)

(** Tell all previews of a root that it has changed *)
let broadcast_update (root : root) =
  Lwt_condition.broadcast root.condition (Updated (lazy (update root)))
