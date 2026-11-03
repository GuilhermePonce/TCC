extends RefCounted
class_name TextExperiment

# Command line entry for the two evaluations: the scenario benchmark and the structural comparison.
func run(args: PackedStringArray) -> int:
	if BenchmarkSuite.is_benchmark_command(args):
		return BenchmarkSuite.run_cli(args)
	if ComplexityEvaluation.is_command(args):
		return ComplexityEvaluation.run_cli(args)
	if args.has("--structure-comparison"):
		return PolicyStructure.run_cli(args)
	if Array(args).any(func(arg: String) -> bool: return arg.begins_with("--multidimensional=")):
		return MultidimensionalEvaluation.run_cli(args)
	_print_help()
	return 0 if args.is_empty() or args.has("--help") else 1

func _print_help() -> void:
	print("Uso: godot --headless --path . -- [opcoes]")
	print("  --benchmark[=RC1,T2-A]    Benchmark por cenario (Uriarte e Ontanon, 2015): categorias, metrica normalizada, media +- desvio")
	print("    --repetitions=N         Repeticoes por cenario com seed variada (padrao 10)")
	print("    --architecture=X        fsm, bt, goap, pal2v ou pal2v_no_pan (padrao: todas)")
	print("    --output=DIR            Pasta dos resultados (benchmark_runs.json e 1_benchmark.txt)")
	print("  --benchmark-table=DIR     Junta os benchmark_runs.json de DIR e imprime a tabela")
	print("  --structure-comparison    Comparacao estrutural das politicas (Iovino et al., 2024); aceita --output=DIR")
	print("  --complexity[=L1,L5]      Complexidade progressiva: cinco niveis de dificuldade e degradacao Delta Q; aceita --repetitions, --architecture, --output")
	print("  --complexity-table=DIR    Junta os complexity_runs.json de DIR e imprime o relatorio")
	print("  --multidimensional=DIR   Avaliacao multidimensional (Gugliermo et al., 2024) sobre o benchmark salvo em DIR")
	print("  --check                   Verificacoes de integridade")
