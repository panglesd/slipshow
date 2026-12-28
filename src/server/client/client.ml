module B64 = Base64
open Brr

let uri kind =
  let ( let* ) x f = Result.bind x f in
  let ( let+ ) x f = Result.map f x in
  let uri = Window.location G.window in
  let uri = Uri.with_fragment_params uri (Uri.Params.of_jstr (Jstr.v "")) in
  let route_segment = Jv.get (Brr.Window.to_jv Brr.G.window) "route_segment" in
  Console.(log [ route_segment ]);
  let* route_segment = route_segment |> Jv.to_string |> B64.decode in
  let* route_segment =
    try Ok (Marshal.from_string route_segment 0)
    with Invalid_argument s | Failure s ->
      Error (`Msg ("Error during unmarshalling: " ^ s))
  in
  let route_segment = Jstr.v kind :: List.map Jstr.v route_segment in
  Console.(log [ Jv.of_list Jv.of_jstr route_segment ]);
  let+ uri =
    Uri.with_path_segments uri route_segment |> Result.map_error (fun e -> `J e)
  in
  Uri.to_jstr uri

let uri kind =
  match uri kind with
  | Error (`Msg s) ->
      Console.(error [ s ]);
      failwith s
  | Error (`J s) ->
      Console.(error [ s ]);
      Jv.throw (Jv.Error.message s)
  | Ok uri -> uri

let uri_poll = uri "polling"
let uri_send = uri "sending"
let elem = El.find_first_by_selector (Jstr.v "#iframes") |> Option.get

let warnings =
  El.find_first_by_selector (Jstr.v "#warnings-slipshow") |> Option.get

let warnings_show =
  El.find_first_by_selector (Jstr.v "#warnings-slipshow-show") |> Option.get

let connection_show =
  El.find_first_by_selector (Jstr.v "#connection-slipshow") |> Option.get

let _unlistener =
  Ev.listen Ev.click
    (fun _ ->
      let show_class = Jstr.v "hide-warnings" in
      El.set_class show_class (not @@ El.class' show_class warnings) warnings)
    (El.as_target warnings_show)

open Proto

let ( !! ) = Jstr.v
let version = ref ""

(* I'm not proud of that. This is set to [previewer'] defined below. I need (?)
   that to cancel a circular dependency: defining [previewer'] requires defining
   the [handle_answer] function which requires [previewer'] *)
let previewer = ref None

let handle_answer msg =
  match !previewer with
  | None -> ()
  | Some previewer ->
      let () =
        match msg with
        | Server_to_client.Update data -> version := data.version
        | _ -> ()
      in
      Previewer.handle_message previewer msg

let proto_request_single ?signal uri msg =
  let open Brr_io.Fetch in
  let body = Body.of_jstr !!msg in
  let init = Request.init ~method':!!"post" ?signal ~body () in
  let req = Request.v ~init uri in
  Brr_io.Fetch.request req

let proto_request uri msg =
  let abort = Abort.controller () in
  let timeout = G.set_timeout ~ms:10000 @@ fun () -> Abort.abort abort in
  let signal = Abort.signal abort in
  let open Fut.Syntax in
  let* x = proto_request_single ~signal uri msg in
  G.stop_timer timeout;
  match x with
  | Error _ as e -> Fut.return e
  | Ok x ->
      let x = Brr_io.Fetch.Response.as_body x in
      Brr_io.Fetch.Body.text x

let proto_request_send msg =
  proto_request uri_send (Client_to_server.to_string msg)

let proto_request_poll id = proto_request uri_poll id

let previewer' =
  let initial_stage =
    G.window |> Window.location |> Uri.fragment |> Jstr.to_string
    |> int_of_string_opt
  in
  let callback i =
    let old_uri = Window.location G.window in
    match Uri.scheme old_uri |> Jstr.to_string with
    | "about" -> ()
    | _ ->
        let history = Window.history G.window in
        let uri =
          let fragment = Jstr.v (string_of_int i) in
          Uri.with_uri ~fragment old_uri |> Result.get_ok
        in
        Window.History.replace_state ~uri history
  in
  let save_drawing ~path ~content =
    let _ = proto_request_send (Save_drawing (path, content)) in
    ()
  in
  let save_coordinate ~id ~coord =
    let coord = Actions_arguments.Gui.to_string coord in
    let _ = proto_request_send (Save_gui_position { id; coord }) in
    ()
  in
  let goto_loc s =
    let _ = proto_request_send (GotoLoc s) in
    ()
  in
  let can_gui =
    Jv.get (Brr.Window.to_jv Brr.G.window) "can_gui" |> Jv.to_bool
  in
  Previewer.create_previewer ?initial_stage ~callback ~save_drawing
    ~include_speaker_view:true ~errors_el:warnings ~steal_focus:true
    ~can_save:true ~can_gui ~save_coordinate ~goto_loc elem

let () = previewer := Some previewer'

let set_connected () =
  El.set_class !!"connected" true connection_show;
  El.set_class !!"disconnected" false connection_show

let set_disconnected () =
  El.set_class !!"connected" false connection_show;
  El.set_class !!"disconnected" true connection_show

let do_and_retry msg =
  let open Fut.Syntax in
  let try_ msg =
    let+ res = proto_request_poll msg in
    match res with
    | Ok raw_data ->
        let res =
          match Server_to_client.of_string (Jstr.to_string raw_data) with
          | Some msg ->
              set_connected ();
              Ok (handle_answer msg)
          | None ->
              Error (`Msg "Could not deserialize message from server to client")
        in
        res
    | Error e -> Error (`Jv e)
  in
  let* res = try_ msg in
  match res with
  | Ok () -> Fut.return ()
  | Error e ->
      set_disconnected ();
      Console.error [ e ];
      let rec wait_for_reconnect () =
        let* () = Fut.tick ~ms:3000 in
        let* result = try_ "" in
        match result with
        | Error e ->
            Console.error [ e ];
            wait_for_reconnect ()
        | Ok () -> Fut.return ()
      in
      wait_for_reconnect ()

let recv () =
  let rec recv_updates () =
    let open Fut.Syntax in
    let* () = do_and_retry !version in
    recv_updates ()
  in
  recv_updates ()

let _ : unit Fut.t = recv ()
