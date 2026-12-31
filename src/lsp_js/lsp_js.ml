open Lsp_client
open Brr
open Brr_webworkers

type request_handler = {
  request : 'a. 'a Linol_lsp.Server_request.t -> 'a Fut.t option;
}

let custom_handler ~request ~notification msg =
  let { request } = request in
  let ( let* ) x f = match x with Ok x -> f x | _ -> None in
  let yojson = Yojson.Safe.from_string (Jstr.to_string msg) in
  let lsp = Linol_jsonrpc.Jsonrpc.Packet.t_of_yojson yojson in
  match lsp with
  | Request ({ id; _ } as req) -> (
      let* (E req) = Linol_lsp.Server_request.of_jsonrpc req in
      match request req with
      | None -> None
      | Some res ->
          let fut =
            let open Fut.Syntax in
            let+ res = res in
            let yojson = Linol_lsp.Server_request.yojson_of_result req res in
            let response = Linol_jsonrpc.Jsonrpc.Response.ok id yojson in
            let yojson = Linol_jsonrpc.Jsonrpc.Response.yojson_of_t response in
            Yojson.Safe.to_string yojson
          in
          Some (`Answer fut))
  | Notification n ->
      let* notif = Linol_lsp.Server_notification.of_jsonrpc n in
      if notification notif then Some `Notif else None
  | Response _ | Batch_response _ | Batch_call _ -> None

let editor client ~uri =
  let workspace = LSPClient.workspace client in
  let uri = Linol_lsp.Lsp.Uri.to_string uri in
  let open Fut.Syntax in
  let+ res = Workspace.display_file workspace ~uri in
  res
  |> Result.map @@ fun view ->
     Option.bind view @@ fun view ->
     LSPPlugin.get view |> Option.map (fun plugin -> (view, plugin))

let offset plugin (pos : Linol_lsp.Types.Position.t) =
  let pos =
    Jv.obj
      [| ("character", Jv.of_int pos.character); ("line", Jv.of_int pos.line) |]
  in
  LSPPlugin.from_position plugin ~pos ()

let show_doc_handler client = function
  | Linol_lsp.Server_request.ShowDocumentRequest
      { external_ = None | Some false; selection; takeFocus; uri } ->
      let res =
        let open Fut.Syntax in
        let+ res = editor client ~uri in
        match res with
        | Ok (Some (view, plugin)) ->
            let () =
              match selection with
              | None -> ()
              | Some { end_; start } ->
                  let transaction =
                    let open Code_mirror.State.TransactionSpec in
                    let offset = offset plugin in
                    let selection =
                      Short { anchor = offset start; head = Some (offset end_) }
                    in
                    create ~selection ~scroll_into_view:true ()
                  in
                  Code_mirror.View.EditorView.dispatch view transaction
            in
            let () =
              match takeFocus with
              | Some false -> ()
              | _ -> Code_mirror.View.EditorView.focus view
            in
            Linol_lsp.Types.ShowDocumentResult.create ~success:true
        | Ok None | Error _ ->
            Linol_lsp.Types.ShowDocumentResult.create ~success:false
      in
      Some res
  | ShowDocumentRequest { external_ = Some true; _ } ->
      Some
        (Fut.return @@ Linol_lsp.Types.ShowDocumentResult.create ~success:false)

let text_edit_handler client = function
  | Linol_lsp.Server_request.WorkspaceApplyEdit
      {
        edit =
          { changeAnnotations = _; changes = Some changes; documentChanges = _ };
        label = _;
      } ->
      let open Fut.Syntax in
      let edits =
        List.map
          (fun (uri, (changes : Linol_lsp.Lsp.Types.TextEdit.t list)) ->
            let+ res = editor client ~uri in
            match res with
            | Ok (Some (view, plugin)) ->
                let change ({ newText; range } : Linol_lsp.Types.TextEdit.t) =
                  Code_mirror.State.ChangeSpec.create
                    ~from:(offset plugin range.start)
                    ~to_:(offset plugin range.end_) ~insert:newText ()
                in
                let changes =
                  List.map change changes
                  |> Code_mirror.State.ChangeSpec.of_list
                in
                let transaction =
                  Code_mirror.State.TransactionSpec.create ~changes ()
                in
                Code_mirror.View.EditorView.dispatch view transaction;
                true
            | _ -> false)
          changes
      in
      let applied =
        let+ applied = Fut.of_list edits in
        let () = Lsp_client.LSPClient.sync client in
        let applied = List.for_all Fun.id applied in
        Linol_lsp.Types.ApplyWorkspaceEditResult.create ~applied ()
      in
      Some applied
  | Linol_lsp.Server_request.WorkspaceApplyEdit
      {
        edit = { changeAnnotations = _; changes = None; documentChanges = _ };
        label = _;
      } ->
      None

let extension_handler : type a.
    LSPClient.t -> a Linol_lsp.Server_request.t -> a Fut.t option =
 fun client x ->
  match x with
  | ShowDocumentRequest _ as x -> show_doc_handler client x
  | WorkspaceApplyEdit _ as x -> text_edit_handler client x
  | _ -> None

let extension_handler client =
  { request = (fun x -> extension_handler client x) }

let preview_to_client :
    (string, Previewer.previewer) Hashtbl.t ->
    string ->
    Proto.Server_to_client.t ->
    unit =
 fun previewers file notif ->
  let previewers = Hashtbl.find_all previewers file in
  List.iter
    (fun previewer -> Previewer.handle_message previewer notif)
    previewers

let notification_handler previewers _client
    (x : Linol_lsp.Server_notification.t) =
  match x with
  | UnknownNotification
      {
        method_ = "slipshow/preview/to-client";
        params =
          Some (`Assoc [ ("file", `String entry_file); ("payload", `String c) ]);
      } ->
      Option.iter
        (preview_to_client previewers entry_file)
        (Proto.Server_to_client.of_string c);
      true
  | _ -> false

(* Taken from
   https://github.com/voodoos/merlin-js/blob/a7367198d332f153ed27de2136d3c6a4af8e206f/example/merlin-lsp-js/main.ml *)
let worker_transport ~custom_handler (worker : Worker.t) : Transport.t =
  let handlers : Transport.Handler.t list ref = ref [] in
  let listener ev =
    let data = Jv.get (Ev.to_jv ev) "data" in
    let msg = Jv.to_jstr data in
    match custom_handler msg with
    | None -> List.iter (fun h -> Transport.Handler.call h msg) !handlers
    | Some (`Answer answer) -> Fut.await answer (Worker.post worker)
    | Some `Notif -> ()
  in
  let _listener =
    Ev.listen Brr_io.Message.Ev.message listener (Worker.as_target worker)
  in
  Transport.create ~send:(Worker.post worker)
    ~subscribe:(fun handler -> handlers := handler :: !handlers)
    ~unsubscribe:(fun handler ->
      handlers :=
        List.filter
          (fun h -> not @@ Transport.Handler.equal h handler)
          !handlers)

type server =
  Worker.t
  * LSPClient.t
  * Linol_lsp.Lsp.Uri.t
  * (string, Previewer.previewer) Hashtbl.t

let create_server ?(root_uri = "file:///workspace") worker_url =
  let worker = Worker.create (Jstr.v worker_url) in
  let open Fut.Result_syntax in
  let extensions =
    Document_highlight.extension () :: Extensions.language_server_extensions ()
  in
  let previewers = Hashtbl.create 10 in
  let client =
    let config =
      (* AI thinks the default timeout, 3s, is too short for the worker's first
         answer: it has to download its script (15MB) and start first. *)
      LSPClientConfig.create ~root_uri ~extensions ~timeout:30_000 ()
    in
    LSPClient.create ~config ()
  in
  let custom_handler =
    custom_handler ~request:(extension_handler client)
      ~notification:(notification_handler previewers client)
  in
  let transport = worker_transport ~custom_handler worker in
  let client = LSPClient.connect client transport in
  let+ () = LSPClient.initializing client in
  let root_uri = Linol_lsp.Lsp.Uri.of_string root_uri in
  (worker, client, root_uri, previewers)

let uri_append root_uri path =
  let root_uri = root_uri |> Linol_lsp.Lsp.Uri.to_path |> Fpath.v in
  let file_path = Fpath.( // ) root_uri path in
  file_path |> Fpath.normalize |> Fpath.to_string |> Linol_lsp.Lsp.Uri.of_path
  |> Linol_lsp.Lsp.Uri.to_string

let extension (_server, client, root_uri, _previewers) ~path =
  let file_uri = uri_append root_uri path in
  LSPClient.plugin client ~file_uri ~language_id:"markdown" ()

let preview ~errors_el preview_element (_server, client, root_uri, previewers)
    ~path =
  let file =
    uri_append root_uri path |> Linol_lsp.Lsp.Uri.of_string
    |> Linol_lsp.Lsp.Uri.to_path
  in
  let () =
    let params = Jv.obj [| ("path", Jv.of_string file) |] in
    LSPClient.notification client ~method_:"slipshow/watch-root" ~params
  in
  let send_event ev =
    let s = Proto.Client_to_server.to_string ev in
    let params =
      Jv.obj [| ("path", Jv.of_string file); ("payload", Jv.of_string s) |]
    in
    LSPClient.notification client ~method_:"slipshow/preview/to-server" ~params
  in
  let goto_loc : Common_types.gui_id -> unit =
   fun loc -> send_event (GotoLoc loc)
  in
  let save_coordinate :
      id:Common_types.gui_id -> coord:Actions_arguments.Gui.t -> unit =
   fun ~id ~coord ->
    let coord = Actions_arguments.Gui.to_string coord in
    send_event (Save_gui_position { id; coord })
  in
  let previewer =
    Previewer.create_previewer ~save_coordinate ~goto_loc
      ~include_speaker_view:false ~steal_focus:false ~can_save:false
      ~can_gui:true ~errors_el preview_element
  in
  Hashtbl.add previewers file previewer
