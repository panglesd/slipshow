open Lwt.Syntax

let server_promise = ref None
let server_port = ref None

let initialize ~ports:port0 ~send_info ~to_lsp_server roots =
  let send_info fmt = Format.kasprintf send_info fmt in
  let rec loop ports =
    match ports with
    | [] ->
        let () =
          send_info "Tried all %s ports, none of them appeared usable"
            (String.concat "," (List.map string_of_int port0))
        in
        Lwt.return_unit
    | port :: ports -> (
        server_port := Some port;
        let to_cancel =
          let+ () = Lwt_unix.sleep 1.0 in
          if !server_port = Some port then
            send_info "Starting preview server on port %d" port
          else send_info "Port %d appears already used" port
        in
        let* try_port =
          Slipshow_server.Server.do_serve ~port
            ~to_lsp_server:(Some to_lsp_server) roots
        in
        match try_port with
        | Ok () -> Lwt.return_unit
        | Error `Addr_in_use ->
            Lwt.cancel to_cancel;
            loop ports)
  in
  loop port0

let initialize ~ports ~send_info ~to_lsp_server roots =
  match !server_promise with
  | None ->
      let lwt = initialize ~ports ~send_info ~to_lsp_server roots in
      server_promise := Some lwt
  | Some _ -> ()

let server_promise () = !server_promise
let server_port () = !server_port
