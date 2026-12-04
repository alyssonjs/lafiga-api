# frozen_string_literal: true

require 'open3'

module Assistente
  # A EDIÇÃO DE IMAGEM do ZaraGod (05/12/2026): tirar o fundo liso, recortar a sobra e reduzir, pelo `convert` do
  # ImageMagick (no `Dockerfile.prod`). Sem gem nova: um processo com tempo e memória limitados, a imagem por stdin e
  # a saída PNG por stdout; nenhum caminho nem texto do usuário entra no comando.
  # - O fundo: a cor do canto (0,0) vira transparente por inundação a partir de toda a borda (uma moldura de 1px com
  #   essa cor liga as quatro bordas), com a tolerância em %. O que tiver a mesma cor DENTRO da figura fica.
  module EditorDeImagem
    class Falhou < StandardError; end

    LIMITE = 10.megabytes
    TEMPO = 30
    BASE = ['timeout', TEMPO.to_s, 'convert', '-limit', 'memory', '256MiB', '-limit', 'area', '128MP'].freeze

    module_function

    def edita(bytes, tira_fundo: true, recorta: true, largura: nil, tolerancia: 12)
      raise Falhou, 'a imagem passa de 10 MB' if bytes.bytesize > LIMITE

      args = ['-[0]', '-auto-orient', '-alpha', 'set']
      if tira_fundo
        cor = cor_do_canto(bytes)
        args += ['-bordercolor', cor, '-border', '1', '-fuzz', "#{tolerancia.to_i}%", '-fill', 'none',
                 '-draw', 'color 0,0 floodfill', '-shave', '1x1']
      end
      args += ['-trim', '+repage'] if recorta
      args += ['-resize', "#{largura.to_i}x#{largura.to_i}>"] if largura
      roda(args + ['png:-'], bytes)
    end

    def cor_do_canto(bytes)
      cor = roda(['-[0]', '-alpha', 'set', '-format', '%[pixel:p{0,0}]', 'info:-'], bytes).strip
      raise Falhou, 'não li a cor do fundo' unless cor.match?(/\A[a-z]+a?\([\d.,%\s]+\)\z|\A[a-z]+\z/i)

      cor
    end

    def roda(args, entrada)
      saida, erro, status = Open3.capture3(*BASE, *args, stdin_data: entrada, binmode: true)
      raise Falhou, (erro.to_s.lines.first&.strip.presence || 'o ImageMagick falhou') unless status.success?
      raise Falhou, 'a imagem saiu vazia' if saida.empty?

      saida
    rescue Errno::ENOENT
      raise Falhou, 'o ImageMagick não está instalado no servidor'
    end
  end
end
