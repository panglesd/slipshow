type root = Server.root = {
  units : Slipshow.Ast.units;
  diagnostics : Diagnosis.t list;
  condition : Proto.Server_to_client.t Lwt_condition.t;
  version : string;
}

type roots = Server_types.roots

let do_watch entry_point compile =
  let callback () =
    let res = compile () in
    let () = Result.iter (fun _ -> Logs.app (fun m -> m "Recompiled!")) res in
    res
  in
  let initial =
    Fpath.Set.singleton @@ Fpath.normalize
    @@ Fpath.( // ) (Fpath.v (Sys.getcwd ())) entry_point
  in
  Lwt_main.run @@ Watcher.watch_and_compile initial ~callback

let generate_version () =
  String.init 10 (fun _ -> Char.chr (97 + Random.int 26))

module Server = Server

let url_host interface =
  match interface with
  | "0.0.0.0" -> "127.0.0.1"
  | "::" -> "[::1]"
  | h when String.contains h ':' -> "[" ^ h ^ "]"
  | h -> h

let do_serve ~ports ~interface entry_point
    (compile :
      unit -> ((Slipshow.Ast.units * Diagnosis.t list) * Fpath.set, _) result) =
  let condition = Lwt_condition.create () in
  let send_event ev = Lwt_condition.broadcast condition ev in
  let content = ref None in
  let callback () =
    let res = compile () in
    match res with
    | Error _ as e -> e
    | Ok ((units, diagnostics), deps) ->
        let root =
          { units; diagnostics; version = generate_version (); condition }
        in
        content := Some root;
        Lwt_condition.broadcast condition (Server_types.update root);
        Ok deps
  in
  let initial =
    Fpath.Set.singleton @@ Fpath.normalize
    @@ Fpath.( // ) (Fpath.v (Sys.getcwd ())) entry_point
  in
  let wac = Watcher.watch_and_compile initial ~callback in
  let dream =
    let open Lwt.Syntax in
    let* res =
      Server.do_serve ~interface ~can_gui:false
        ~to_lsp_server:(fun msg root ->
          match msg with
          | Ping -> Lwt_condition.broadcast root.condition Pong
          | UpdateFrom version ->
              if not @@ String.equal version root.version then
                send_event (Server_types.update root)
                (* else wait_for_event root roots file *)
          | Save_drawing (path, drawing) ->
              let from = root.units.directory in
              let path = Fpath.v path in
              if
                Fpath.has_ext ".draw" path
                && Fpath.Map.mem path root.units.files
              then (
                let path = Fpath.( // ) from path in
                Dream.log "Saving drawing in %a with from %a" Fpath.pp path
                  Fpath.pp from;
                let res = Bos.OS.File.write path drawing in
                match res with
                | Ok () -> send_event (Saved (Fpath.to_string path))
                | Error (`Msg err) ->
                    let msg =
                      Format.asprintf "Could not write %a: %s" Fpath.pp path err
                    in
                    send_event (Notify msg))
              else
                let msg =
                  Format.asprintf "Path %a is not part of the current unit"
                    Fpath.pp path
                in
                send_event (Notify msg)
          | GotoLoc _ | Save_gui_position _ -> send_event Pong)
        ~ports:(Common_types.Ranges.to_list ports)
        ((fun _ -> !content), fun () -> [ Fpath.v "-" ])
    in
    match res with
    | Ok (port, server_promise) ->
        Logs.app (fun m ->
            m
              "Visit http://%s:%d to view your presentation, with \
               auto-reloading on file changes."
              (url_host interface) port);
        let+ () = server_promise in
        Ok ()
    | Error errs ->
        let errs = String.concat "\n" errs in
        Lwt.return_error
          (`Msg
             (Format.asprintf
                "Could not start the preview server on %s and %a: %s" interface
                Common_types.Ranges.pp ports errs))
  in
  Lwt.pick [ dream; Lwt.map Result.ok wac ]
