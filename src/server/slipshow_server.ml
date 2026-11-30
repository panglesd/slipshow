type to_server = Server.to_server =
  | Update
  | Control of Proto.Server_to_client.control
  | ActivateGUI of Common_types.gui_id
  | DeActivateGUI
  | Notify of string

type root = Server.root = {
  units : Slipshow.Ast.units;
  diagnostics : Diagnosis.t list;
  condition : to_server Lwt_condition.t;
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
  | "0.0.0.0" | "::" -> "127.0.0.1"
  | h when String.contains h ':' -> "[" ^ h ^ "]"
  | h -> h

let do_serve ~ports ~interface entry_point
    (compile :
      unit -> ((Slipshow.Ast.units * Diagnosis.t list) * Fpath.set, _) result) =
  let condition = Lwt_condition.create () in
  let content = ref None in
  let callback () =
    let res = compile () in
    match res with
    | Error _ as e -> e
    | Ok ((units, diagnostics), deps) ->
        content :=
          Some { units; diagnostics; version = generate_version (); condition };
        Lwt_condition.broadcast condition Update;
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
      Server.do_serve ~interface ~to_lsp_server:None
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
        let errs = List.map Unix.error_message errs |> String.concat "\n" in
        Lwt.return_error
          (`Msg
             (Format.asprintf
                "Could not start the preview server on %s and %a: %s" interface
                Common_types.Ranges.pp ports errs))
  in
  Lwt.pick [ dream; Lwt.map Result.ok wac ]
