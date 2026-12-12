# frozen_string_literal: true

module Regras
  # O NÚCLEO DAS REGRAS DE MAGIA no servidor (doc 56). O mesmo TypeScript que o jogo e a mesa usam
  # (`front-lafiga/src/jogo/regras/magias/`), empacotado num JS só (`vendor/regras/regras-magias.js`, gerado por
  # `front-lafiga/scripts/regras/empacota-regras-magias.mjs`), roda aqui num V8 embutido (mini_racer). O servidor é a
  # autoridade: monta o retrato, dá os dados (a semente) e aplica os eventos pelos serviços que já existem.
  #
  # - Um `MiniRacer::Context` por processo, criado na primeira chamada (e de novo depois de um fork do Puma: o contexto
  #   do V8 não atravessa o fork). As chamadas passam por um Mutex: o contexto é um só e a conjuração leva ~1 ms.
  # - A porta é texto → texto (`RegrasMagias.conjurar(json)`): nada de objeto Ruby atravessando para o JS.
  # - O JS não tem relógio, rede, disco nem `Math.random`: os dados vêm da entrada (`dados: { semente, inicio }`).
  module Magias
    CAMINHO = Rails.root.join('vendor', 'regras', 'regras-magias.js')
    LIMITE_MS = 2_000
    MEMORIA_BYTES = 64 * 1024 * 1024

    class Erro < StandardError; end
    # sem a gem (Windows, bundle sem o mini_racer) ou sem o pacote: o endpoint responde 503 e o cliente cai no caminho local
    class Indisponivel < Erro; end

    @trava = Mutex.new
    @contexto = nil
    @pid = nil

    class << self
      # Hash (a entrada do núcleo, ver `esquema.ts`) → Hash `{ 'eventos' => [...], 'estadoNovo' => {...}, 'dados' => {...} }`.
      def conjura(entrada)
        texto = avalia("RegrasMagias.conjurar(#{JSON.generate(JSON.generate(entrada))})")
        saida = JSON.parse(texto)
        Rails.logger.error("Regras::Magias: erro interno do núcleo: #{saida['erro']}") if saida['erro']
        saida
      end

      # os ids (apiIndex) que o núcleo resolve hoje
      def magias
        JSON.parse(avalia('RegrasMagias.magias()'))
      end

      def versao
        avalia('RegrasMagias.versao()')
      end

      # o sha256 das fontes TS que geraram o pacote (o cabeçalho; o teste do front confere que não está velho)
      def fonte
        File.foreach(CAMINHO).first(4).join[/^\/\/ fonte-sha256: ([0-9a-f]{64})$/, 1]
      rescue Errno::ENOENT
        nil
      end

      def disponivel?
        defined?(::MiniRacer) && File.exist?(CAMINHO) ? true : false
      end

      # descarta o contexto (os testes; um erro de memória do V8)
      def reinicia!
        @trava.synchronize { descarta! }
      end

      private

      def avalia(codigo)
        @trava.synchronize do
          ctx = contexto!
          begin
            ctx.eval(codigo)
          rescue ::MiniRacer::V8OutOfMemoryError, ::MiniRacer::ScriptTerminatedError => e
            descarta!
            raise Erro, "o núcleo das regras parou: #{e.class.name.demodulize}"
          rescue ::MiniRacer::Error => e
            raise Erro, e.message
          end
        end
      end

      def contexto!
        raise Indisponivel, 'mini_racer ausente' unless defined?(::MiniRacer)
        raise Indisponivel, "pacote ausente: #{CAMINHO}" unless File.exist?(CAMINHO)

        descarta! if @pid && @pid != Process.pid
        @contexto ||= begin
          ctx = ::MiniRacer::Context.new(timeout: LIMITE_MS, max_memory: MEMORIA_BYTES)
          ctx.eval(File.read(CAMINHO, encoding: 'UTF-8'), filename: 'regras-magias.js')
          @pid = Process.pid
          ctx
        end
      end

      def descarta!
        @contexto&.dispose if @contexto.respond_to?(:dispose)
        @contexto = nil
        @pid = nil
      end
    end
  end
end
