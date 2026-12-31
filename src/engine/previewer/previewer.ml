open Brr

module Msg = struct
  type msg = Communication.t

  let of_jv m : msg option = m |> Jv.to_string |> Communication.of_string
end

type previewer = {
  mutable stage : int;
  mutable index : int;
  panels : Brr.El.t array;
  errors_el : Brr.El.t;
  preview_status : Brr.El.t;
  notifications_el : Brr.El.t;
  ids : string * string;
  include_speaker_view : bool;
  mutable should_refresh : bool;
  mutable version : string;
}

let send_message panel payload =
  let content_window w =
    Jv.get (Brr.El.to_jv w) "contentWindow" |> Window.of_jv
  in
  let window = content_window panel in
  let msg =
    (* Currently, the ID does not matter... *)
    { payload; id = "TODO" } |> Communication.to_string |> Jv.of_string
  in
  Window.post_message window ~msg

let () = Random.self_init ()

let css =
  {|
.right-panel1.active_panel, .right-panel2.active_panel {
  z-index: 1;
}
.right-panel1, .right-panel2 {
    z-index: 0;
    width:100%;
    position:absolute;
    top:0;
    bottom:0;
    left:0;
    right:0;
    border:0;
    height:100%
}
.preview-status-elem {
    position: absolute;
    top: 20px;
    right: 132px;
    width: 50px;
    height: 50px;
    z-index: 10;
    display: block;

    border: 5px solid rgba(150, 150, 150);
    border-top: 5px solid #3498db;
    border-radius: 50%;
    animation: spin 1s linear infinite;
}

/* Define the rotation */
@keyframes spin {
    0% { transform: rotate(0deg); }
    100% { transform: rotate(360deg); }
}

/* Hide when active */
.preview-status-elem.preview-status {
    display: none;
}
.slipshow-notification-elem {
    position:absolute;
    top:0;
    right:0;
    z-index: 1000;
}
.slipshow-notification-elem > div {
    border: 2px solid black;
    border-radius: 10px;
    padding: 30px;
    margin: 10px;
    background-color: white;
}
|}

let preview_status_class = Jstr.v "preview-status"

let create_previewer ?(initial_stage = 0) ?(callback = fun _ -> ())
    ?(save_drawing = fun ~path:_ ~content:_ -> ()) ~save_coordinate ~goto_loc
    ~include_speaker_view ~errors_el ~steal_focus ~can_save ~can_gui root =
  let ( !! ) = Jstr.v in
  let name1 = Random.int 1000000 |> string_of_int |> fun s -> "id" ^ s in
  let name2 = Random.int 1000000 |> string_of_int |> fun s -> "id" ^ s in
  let ids = [| name1; name2 |] in
  let panel1 =
    El.iframe ~at:[ At.name !!name1; At.class' !!"right-panel1" ] []
  in
  let panel2 =
    El.iframe ~at:[ At.name !!name2; At.class' !!"right-panel2" ] []
  in
  let preview_status =
    El.div ~at:[ At.class' !!"preview-status-elem preview-status" ] []
  in
  let notifications_el =
    El.div ~at:[ At.class' !!"slipshow-notification-elem" ] []
  in
  let css = El.style [ El.txt' css ] in
  let () =
    El.append_children root
      [ panel1; panel2; css; preview_status; notifications_el ]
  in
  let panels = [| panel1; panel2 |] in
  let is_speaker_view_open = ref false in
  let p =
    {
      stage = initial_stage;
      index = 0;
      panels;
      ids = (name1, name2);
      include_speaker_view;
      errors_el;
      preview_status;
      notifications_el;
      should_refresh = true;
      version = "";
    }
  in
  let _ =
    Ev.listen Brr_io.Message.Ev.message
      (fun event ->
        let ( let> ) x f = Option.iter f x in
        let> source = Brr_io.Message.Ev.source (Ev.as_type event) in
        let source_name = Jv.get source "name" |> Jv.to_string in
        let raw_data : Jv.t = Brr_io.Message.Ev.data (Ev.as_type event) in
        let from_current = String.equal source_name ids.(p.index)
        and from_other = String.equal source_name ids.(1 - p.index) in
        (* Other windows can send messages in a different format *)
        let msg =
          if from_current || from_other then Msg.of_jv raw_data else None
        in
        if from_current then
          match msg with
          | Some { payload = State (new_stage, _mode); id = _ } ->
              callback new_stage;
              p.stage <- new_stage
          | Some { payload = Open_recording_panel; id = _ } ->
              p.should_refresh <- false
          | Some { payload = Close_recording_panel; id = _ } ->
              p.should_refresh <- true
          | Some { payload = Open_speaker_notes; id = _ } ->
              is_speaker_view_open := true
          | Some { payload = Close_speaker_notes; id = _ } ->
              is_speaker_view_open := false
          | Some { payload = Ready; id = _ } ->
              if can_save then send_message panels.(p.index) Can_save;
              if can_gui then send_message panels.(p.index) Can_gui
          | Some { payload = Save_drawing (path, content); id = _ } ->
              save_drawing ~path ~content
          | Some { payload = SaveCoordinates { x; y; scale; id; w; h }; _ } ->
              save_coordinate ~id
                ~coord:
                  { Actions_arguments.Gui.x; y; scale; width = w; height = h }
          | Some { payload = GotoLoc loc; _ } -> goto_loc loc
          | None
          | Some { payload = Speaker_notes _; _ }
          | Some { payload = Drawing _; _ }
          | Some { payload = Send_all_drawing; _ }
          | Some { payload = Receive_all_drawing _; _ }
          | Some { payload = Next; _ }
          | Some { payload = Previous; _ }
          | Some { payload = Can_save; _ }
          | Some { payload = Can_gui; _ }
          | Some { payload = ActivateGUI _; _ }
          | Some { payload = DeActivateGUI; _ } ->
              ()
        else if from_other then
          match msg with
          | Some { payload = Ready; id = _ } ->
              Jv.set (El.to_jv panels.(p.index)) "srcdoc" (Jv.of_string "");
              let () = El.set_class preview_status_class true preview_status in
              if can_save then send_message panels.(1 - p.index) Can_save;
              if can_gui then send_message panels.(1 - p.index) Can_gui;
              if !is_speaker_view_open then
                send_message panels.(1 - p.index) Open_speaker_notes;
              p.index <- 1 - p.index;
              El.set_class (Jstr.v "active_panel") true panels.(p.index);
              let () =
                if steal_focus then
                  let contentDocument el =
                    Jv.get (El.to_jv el) "contentDocument" |> Document.of_jv
                  in
                  (* Depending on whether a speaker view is possible, the focus
                   target is not accessible the same way *)
                  let focus_target =
                    let d = contentDocument panels.(p.index) in
                    match
                      Document.find_el_by_id d
                        (Jstr.v "slipshow__internal_iframe")
                    with
                    | Some iframe -> iframe
                    | None -> panels.(p.index)
                  in
                  El.set_has_focus true focus_target
              in
              El.set_class (Jstr.v "active_panel") false panels.(1 - p.index)
          | Some
              {
                payload =
                  ( Open_speaker_notes | Close_speaker_notes
                  | Open_recording_panel | Close_recording_panel
                  | Send_all_drawing | Next | Previous | Can_save | Can_gui
                  | DeActivateGUI
                  | State (_, _)
                  | Speaker_notes _ | Drawing _ | Receive_all_drawing _
                  | Save_drawing (_, _)
                  | ActivateGUI _ | SaveCoordinates _ | GotoLoc _ );
                id = _;
              }
          | None ->
              ()
        else ())
      (Window.as_target G.window)
  in
  p

let set_errors errors_el warnings =
  let innerhtml el v =
    let _ = Jv.set (El.to_jv el) "innerHTML" (Jv.of_string v) in
    ()
  in
  innerhtml errors_el warnings

let set_srcdoc { index; panels; errors_el; preview_status; _ }
    (slipshow, warnings) =
  set_errors errors_el warnings;
  try Jv.set (El.to_jv panels.(1 - index)) "srcdoc" (Jv.of_string slipshow)
  with exn ->
    El.set_class preview_status_class true preview_status;
    Console.(log [ "exception"; Printexc.to_string exn ])

let notify (previewer : previewer) notif =
  let el = previewer.notifications_el in
  let open Brr in
  let n = El.div [ El.txt' notif ] in
  El.append_children el [ n ];
  let _cancel = G.set_timeout ~ms:8000 @@ fun () -> El.remove n in
  ()

let guard_open_recording_panel previewer f =
  if previewer.should_refresh then f ()
  else
    notify previewer
      "Refresh of the preview is disabled when the drawing record panel is open"

let preview ?options ?slipshow_js previewer source =
  guard_open_recording_panel previewer @@ fun () ->
  let () = El.set_class preview_status_class false previewer.preview_status in
  let starting_state = previewer.stage in
  let has_speaker_view = previewer.include_speaker_view in
  let this_file = Fpath.v "-" in
  let directory = Fpath.v "./" in
  let read_file f =
    if Fpath.equal this_file f then Ok (Some source) else Ok None
  in
  let slipshow, warnings =
    Slipshow.convert ~embed_loc:true ~directory ~has_speaker_view ?slipshow_js
      ?options ~read_file ~autofocus:false ~starting_state this_file
  in
  let warnings =
    List.map
      (Format.asprintf "%a@.@."
         (Grace_ansi_renderer.pp_diagnostic ?config:None
            ~code_to_string:Diagnosis.to_code))
      warnings
    |> List.map (Ansi.process (Ansi.create ()))
    |> String.concat ""
  in
  set_srcdoc previewer (slipshow, warnings)

let preview_compiled previewer (delayed, warnings) =
  guard_open_recording_panel previewer @@ fun () ->
  let () = El.set_class preview_status_class false previewer.preview_status in
  let starting_state = Some previewer.stage in
  let slipshow = Slipshow.add_starting_state delayed starting_state in
  set_srcdoc previewer (slipshow, warnings)

let ids { ids; _ } = ids

let next (previewer : previewer) =
  let current_window = previewer.panels.(previewer.index) in
  send_message current_window Next

let previous (previewer : previewer) =
  let current_window = previewer.panels.(previewer.index) in
  send_message current_window Previous

let activate_gui (previewer : previewer) id =
  let current_window = previewer.panels.(previewer.index) in
  send_message current_window (ActivateGUI id)

let deactivate_gui (previewer : previewer) =
  let current_window = previewer.panels.(previewer.index) in
  send_message current_window DeActivateGUI

let handle_message previewer msg =
  match msg with
  | Proto.Server_to_client.Pong -> ()
  | Update data ->
      if not @@ String.equal previewer.version data.version then (
        guard_open_recording_panel previewer @@ fun () ->
        previewer.version <- data.version;
        preview_compiled previewer data.content)
  | Control (Movement Forward) -> next previewer
  | Control (Movement Backward) -> previous previewer
  | Saved path -> notify previewer ("Saved drawing as: " ^ path)
  | Notify msg -> notify previewer msg
  | Replace (Some id) -> activate_gui previewer id
  | Replace None -> deactivate_gui previewer
