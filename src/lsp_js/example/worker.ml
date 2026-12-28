let () =
  let oc_worker s = Js_of_ocaml.Worker.post_message (Js_of_ocaml.Js.string s) in
  Lsp_worker.run oc_worker
