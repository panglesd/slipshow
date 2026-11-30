open Lwt.Syntax

let initialize ~ports ~interface ~send_info ~to_lsp_server roots =
  Lwt.async @@ fun () ->
  let send_info fmt = Format.kasprintf send_info fmt in
  let+ res =
    Slipshow_server.Server.do_serve ~interface
      ~ports:(Common_types.Ranges.to_list ports)
      ~to_lsp_server:(Some to_lsp_server) roots
  in
  match res with
  | Error errs ->
      let errs = List.map Unix.error_message errs |> String.concat "\n" in
      send_info "Could not start the preview server on %s and %a: %s" interface
        Common_types.Ranges.pp ports errs
  | Ok (port, _server_promise) ->
      send_info "Starting preview server at http://%s:%d"
        (Slipshow_server.url_host interface)
        port

let saved_res = ref None

let initialize ~ports ~interface ~send_info ~to_lsp_server roots =
  match !saved_res with
  | None ->
      let res = initialize ~ports ~interface ~send_info ~to_lsp_server roots in
      saved_res := Some res
  | Some res -> res
