open Brr

module L =
  Lspishow.Make
    (Worker_io)
    (struct
      let sleep = Js_of_ocaml_lwt.Lwt_js.sleep

      let start_preview :
          send_info:(string -> unit) ->
          to_lsp_server:(Proto.Client_to_server.t -> Roots.root -> unit) ->
          Server_types.roots ->
          unit =
       fun ~send_info:_ ~to_lsp_server:_ _ -> ()
      (* Preview.start *)

      let read_file _ = Error (`Msg "No fs in this setting")
      let write_file _ _ = Error (`Msg "No fs in this setting")
      let find_files _ _ = Ok []
    end)

let run oc =
  let ic = Worker_io.create_in_channel () in
  let on_message ev =
    let ev = Ev.as_type ev in
    let data : Jv.t = Brr_io.Message.Ev.data ev in
    Worker_io.push_message ic (Jv.to_string data)
  in
  let _unlistener = Ev.listen Brr_io.Message.Ev.message on_message G.target in
  let lsp_server = new L.lsp_server in
  Lwt.async (fun () -> L.run lsp_server ic oc ())
