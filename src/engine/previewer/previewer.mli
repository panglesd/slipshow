type previewer

(** A previewer is meant for "live previewing without flickering".

    To create a previewer, you {e need} to provide an HTML element that contains
    exactly:
    - Nothing

    When you have a previewer, you can preview a source. For the moment, it has
    to be a {e source}: you cannot pass it a compiled file. *)

val create_previewer :
  ?initial_stage:int ->
  ?callback:(int -> unit) ->
  ?save_drawing:(path:string -> content:string -> unit) ->
  save_coordinate:
    (id:Common_types.gui_id -> coord:Actions_arguments.Gui.t -> unit) ->
  goto_loc:(Common_types.gui_id -> unit) ->
  include_speaker_view:bool ->
  errors_el:Brr.El.t ->
  steal_focus:bool ->
  can_save:bool ->
  can_gui:bool ->
  Brr.El.t ->
  previewer

val preview :
  ?options:Slipshow.Frontmatter.Global.t ->
  ?slipshow_js:Slipshow.Uri.t ->
  previewer ->
  string ->
  unit

val preview_compiled : previewer -> Slipshow.delayed * string -> unit
val ids : previewer -> string * string
val next : previewer -> unit
val previous : previewer -> unit
val activate_gui : previewer -> Common_types.gui_id -> unit
val deactivate_gui : previewer -> unit
val notify : previewer -> string -> unit
val handle_message : previewer -> Proto.Server_to_client.t -> unit
