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
    let parser_ s =
      match s with "-" -> Ok std | s -> Ok (`File (Fpath.v s))
    in
    let printer fmt = function
      | `File s -> Format.fprintf fmt "%a" Fpath.pp s
      | _ -> Format.fprintf fmt "-"
    in
    Arg.conv (parser_, printer)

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

  let serve ~port ~ports ~compile_args:{ Compile_args.input; output } =
    let output = Utils.output_of_input ~ext:"html" output input in
    let* input, output = Compile.force_file_io input output in
    let ports =
      match port with None -> ports | Some p -> Common_types.Ranges.List [ p ]
    in
    Run.serve ~input ~output ~ports |> handle_error

  let port =
    let doc = "Which port to use. Take precedence over --ports." in
    Arg.(value & opt (some int) None & info ~docv:"PORT" ~doc [ "port"; "p" ])

  let ports =
    let doc =
      "Which ports to try. First one available is used. Either 'START..END' \
       for a range of ports to try, or a comma-separated list."
    in
    let port_arg =
      let int_list = Arg.(list int) in
      let docv = Printf.sprintf "INT..INT or %s" (Arg.Conv.docv int_list) in
      let parser s =
        let fallback () =
          match Arg.Conv.parser int_list s with
          | Ok s -> Ok (Common_types.Ranges.List s)
          | Error _ -> Error (Printf.sprintf "Could not match with %s" docv)
        in
        match String.split_on_char '.' s with
        | [ i; ""; j ] -> (
            match (int_of_string_opt i, int_of_string_opt j) with
            | Some i, Some j when i <= j ->
                Ok (Common_types.Ranges.Range (i, j))
            | Some _, Some _ -> Error "In P1..P2 P1 has to be smaller than P2"
            | _ -> fallback ())
        | _ -> fallback ()
      in
      let pp = Common_types.Ranges.pp in
      Arg.Conv.make ~docv ~parser ~pp ()
    in
    let default = Common_types.Ranges.Range (8080, 8180) in
    Arg.(value & opt port_arg default & info ~docv:"PORTS" ~doc [ "ports" ])

  let term =
    let open Term.Syntax in
    let+ compile_args = Compile_args.term
    and+ () = setup_log
    and+ port = port
    and+ ports = ports in
    serve ~port ~ports ~compile_args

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
    let+ () = Term.const () and+ _ = stdio and+ ports = Serve.ports in
    let module Lsp =
      Lspishow.Make
        (Linol_lwt.IO_lwt)
        (struct
          let sleep = Lwt_unix.sleep
          let start_preview = Lsp_preview.initialize ~ports
        end)
    in
    let server = new Lsp.lsp_server in
    match Lwt_main.run (Lsp.run server Lwt_io.stdin Lwt_io.stdout ()) with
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
