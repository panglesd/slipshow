open Cmdliner

let setup_log style_renderer level =
  Fmt_tty.setup_std_outputs ?style_renderer ();
  Logs.set_level level;
  Logs.set_reporter (Logs_fmt.reporter ());
  ()

let setup_log =
  Term.(const setup_log $ Fmt_cli.style_renderer () $ Logs_cli.level ())

let handle_error = function Ok _ as x -> x | Error (`Msg msg) -> Error msg

module Custom_conv = struct
  let io std =
    let parser s = match s with "-" -> Ok std | s -> Ok (`File (Fpath.v s)) in
    let printer fmt = function
      | `File s -> Format.fprintf fmt "%a" Fpath.pp s
      | _ -> Format.fprintf fmt "-"
    in
    let completion = Arg.Completion.complete_files in
    Arg.Conv.make ~completion ~docv:"VALUE" ~parser ~pp:printer ()

  let input = io `Stdin
  let output = io `Stdout
end

module Compile_args = struct
  let output =
    let doc =
      "Output file path. When absent, generate a filename based on the input \
       name. Use - for stdout."
    in
    Arg.(
      value
      & opt (some Custom_conv.output) None
      & info ~docv:"PATH" ~doc [ "o"; "output" ])

  let input =
    let doc =
      "$(docv) is the CommonMark file to process. Reads from $(b,stdin) if \
       $(b,-) is specified."
    in
    Arg.(value & pos 0 Custom_conv.input `Stdin & info [] ~doc ~docv:"FILE.slp")

  type compile_args = {
    input : [ `File of Fpath.t | `Stdin ];
    output : [ `File of Fpath.t | `Stdout ] option;
  }

  let term =
    let open Term.Syntax in
    let+ input = input and+ output = output in
    { input; output }
end

module Utils = struct
  let output_of_input ~ext output input =
    let filename_of_input input = Fpath.set_ext ext input in
    match (output, input) with
    | None, `File input -> `File (filename_of_input input)
    | None, `Stdin -> `Stdout
    | Some (`File dir), `File input when Fpath.is_dir_path dir ->
        `File (Fpath.append dir (filename_of_input input))
    | Some f, _ -> f
end

module Compile = struct
  let watch =
    let doc = "Watch the input file, and recompile when changes happen." in
    Arg.(value & flag & info ~docv:"" ~doc [ "watch" ])

  let ( let* ) = Result.bind

  let force_file_io input output =
    let* input =
      match input with
      | `File input -> Ok input
      | `Stdin -> Error "Standard input cannot be used in serve nor watch mode"
    in
    match output with
    | `File o -> Ok (input, o)
    | `Stdout -> Error "Standard output cannot be used in serve nor watch mode"

  let compile ~watch ~compile_args:{ Compile_args.input; output } =
    let () =
      match Sys.getenv_opt "SLIPSHOW__SECRET__NO_ENGINE" with
      | Some "TRUE" -> Slipshow.set_no_engine ()
      | _ -> ()
    in
    let output = Utils.output_of_input ~ext:"html" output input in
    if watch then
      let* input, output = force_file_io input output in
      Run.watch ~input ~output |> handle_error
    else Run.compile ~input ~output |> Result.map ignore |> handle_error

  let term =
    let open Term.Syntax in
    let+ watch = watch
    and+ compile_args = Compile_args.term
    and+ () = setup_log in
    compile ~compile_args ~watch

  let cmd =
    let doc =
      "Compile a slipshow source file into a slipshow html presentation"
    in
    let man = [] in
    let info = Cmd.info "compile" ~version:Slipshow_version.full ~doc ~man in
    Cmd.v info term
end

module Serve = struct
  let ( let* ) = Result.bind

  let serve ~ports ~interface ~compile_args:{ Compile_args.input; output } =
    let output = Utils.output_of_input ~ext:"html" output input in
    let* input, output = Compile.force_file_io input output in
    Run.serve ~input ~output ~ports ~interface |> handle_error

  let ports =
    let doc =
      "Which port(s) to use. Accepts a comma-separated list of either a PORT, \
       or a START..END range. Tries them one after the other until one is \
       free."
    in
    let port_arg =
      let range =
        let docv = Common_types.Ranges.docv in
        let pp = Common_types.Ranges.pp_range in
        let parser = Common_types.Ranges.parse_range in
        Arg.Conv.make ~docv ~parser ~pp ()
      in
      Arg.list range
    in
    let default = [ Common_types.Ranges.Range (8080, 8180) ] in
    let docv = Common_types.Ranges.docvl in
    Arg.(value & opt port_arg default & info ~docv ~doc [ "port"; "p" ])

  let interface =
    let doc =
      "On which address to bind. Use 0.0.0.0 to expose the preview server to \
       the network. By default, it is only reachable from this computer."
    in
    (* We serve on [127.0.0.1] by default since in musl libc library, localhost
       would trigger a DNS request (which might not resolve) *)
    let default = "127.0.0.1" in
    let docv = "ADDR" in
    Arg.(value & opt string default & info ~docv ~doc [ "bind"; "host" ])

  let term =
    let open Term.Syntax in
    let+ compile_args = Compile_args.term
    and+ () = setup_log
    and+ ports = ports
    and+ interface = interface in
    serve ~ports ~compile_args ~interface

  let cmd =
    let doc =
      "Serve a live preview of a slipshow presentation, with hot-reloading"
    in
    let man = [] in
    let info = Cmd.info "serve" ~version:Slipshow_version.full ~doc ~man in
    Cmd.v info term
end

module Markdownify = struct
  let do_ ~input ~output =
    let output = Utils.output_of_input ~ext:"noattrs.md" output input in
    Run.markdown_compile ~input ~output |> handle_error

  let term =
    let open Term.Syntax in
    let+ input = Compile_args.input
    and+ output = Compile_args.output
    and+ () = setup_log in
    do_ ~input ~output

  let cmd =
    let doc =
      "Compile a slipshow source into a pure Markdown file, effectively \
       removing presentation attributes"
    in
    let man = [] in
    let info = Cmd.info "markdown" ~version:Slipshow_version.full ~doc ~man in
    Cmd.v info term
end

module Theme = struct
  let term_all =
    let open Term.Syntax in
    let+ () = Term.const () in
    Themes.all
    |> List.iter (fun t ->
        Format.printf "%s\n  %s\n" (Themes.to_string t) (Themes.description t));
    Ok ()

  let all =
    let doc = "List all builtin themes. Default command." in
    let man = [] in
    let info = Cmd.info "list" ~version:Slipshow_version.full ~doc ~man in
    Cmd.v info term_all

  let cmd =
    let doc = "Manages themes for slipshow presentations" in
    let man = [] in
    let info = Cmd.info "themes" ~version:Slipshow_version.full ~doc ~man in
    Cmd.group ~default:term_all info [ all ]
end

module Lsp = struct
  let stdio =
    let doc =
      "Does nothing, but some editors start their LSP with this flag, so it \
       needs to be accepted."
    in
    Arg.(value & flag & info ~doc [ "stdio" ])

  let term =
    let open Term.Syntax in
    let+ () = Term.const ()
    and+ _ = stdio
    and+ ports = Serve.ports
    and+ interface = Serve.interface in
    let module Lsp =
      Lspishow.Make
        (Linol_lwt.IO_lwt)
        (struct
          let sleep = Lwt_unix.sleep
          let start_preview = Lsp_preview.initialize ~ports ~interface
          let read_file = Bos.OS.File.read

          let write_file filename content =
            try
              (* This test is just to give a better error message *)
              let directory = Fpath.parent filename |> Fpath.to_string in
              if not (Sys.is_directory directory) then
                Error (`Msg (directory ^ " is not a directory"))
              else
                Out_channel.with_open_text (Fpath.to_string filename)
                @@ fun oc ->
                Out_channel.output_string oc content;
                Ok ()
            with exn -> Error (`Msg (Printexc.to_string exn))

          let find_files sat path =
            let is_slip p = Ok (sat p) in
            Bos.OS.Dir.fold_contents ~traverse:`Any ~elements:(`Sat is_slip)
              (fun p acc -> p :: acc)
              [] path
        end) in
    let server = new Lsp.lsp_server in
    match
      Lwt_main.run (snd @@ Lsp.run server Lwt_io.stdin Lwt_io.stdout ())
    with
    | () -> Ok ()
    | exception e ->
        let e = Printexc.to_string e in
        Error ("error: " ^ e)

  let cmd =
    let doc =
      "Run the LSP server. This command should probably be called by your \
       editor."
    in
    let info : Cmd.info = Cmd.info ~doc "lsp" in
    Cmd.v info term
end

let group =
  let doc = "A tool to compile and preview slipshow presentation" in
  let man = [] in
  let info = Cmd.info "slipshow" ~version:Slipshow_version.full ~doc ~man in
  Cmd.group info [ Compile.cmd; Serve.cmd; Markdownify.cmd; Theme.cmd; Lsp.cmd ]

let main () = exit (Cmd.eval_result group)
let () = main ()
