# frozen_string_literal: true

require 'base64'
require 'csv'
require 'zlib'

module Assistente
  # OS ANEXOS do chat do ZaraGod (04/12/2026, a mesa): imagens, PDFs e planilhas vão junto com a pergunta nova.
  # O front manda cada arquivo em base64 (`[{ nome:, tipo:, dados: }]`); aqui viram os blocos do Claude:
  #   - imagem (PNG, JPEG, GIF, WebP) → bloco `image`;
  #   - PDF → bloco `document` (o Claude lê o texto e as páginas);
  #   - planilha XLSX → cada aba em CSV, num `document` de texto (lida aqui, com Zlib + Nokogiri, sem gem nova);
  #   - CSV, TSV, TXT, MD, JSON → `document` de texto.
  # O tipo sai dos BYTES (a assinatura do arquivo), nunca do nome ou do `tipo` que o front diz; o que não for
  # reconhecido, ou passar dos tetos, vira `Responde::PerguntaInvalida` com a mensagem para o usuário.
  # Os anexos vão só na pergunta nova (não voltam no histórico) e não são guardados no servidor.
  #
  # AS IMAGENS PARA A WIKI (04/12/2026, a mesa): cada imagem anexada, e cada foto JPEG de dentro de um PDF, ganha uma
  # referência `anexo:N` (um texto logo antes do bloco `image`). O ZaraGod põe `anexo:N` numa página da wiki e o
  # `WikiDoMestre` troca pela URL da imagem guardada (`#imagens` dá os bytes de cada N).
  class Anexos
    MAXIMO = 5
    TETO_DA_IMAGEM = 5.megabytes
    TETO_DO_PDF = 10.megabytes
    TETO_DO_TEXTO = 2.megabytes
    TETO_DO_TOTAL = 15.megabytes
    CARACTERES_POR_ARQUIVO = 60_000
    EXTENSOES_DE_TEXTO = %w[csv tsv txt md json].freeze
    IMAGENS = {
      "\x89PNG".b => 'image/png', "\xFF\xD8\xFF".b => 'image/jpeg', 'GIF8'.b => 'image/gif'
    }.freeze

    def self.blocos(anexos)
      new(anexos).blocos
    end

    # { N => { bytes:, tipo:, nome: } }: as imagens com referência, depois de `blocos`.
    attr_reader :imagens

    def initialize(anexos)
      @anexos = Array(anexos).map do |a|
        a = a.to_unsafe_h if a.respond_to?(:to_unsafe_h)
        a.to_h.symbolize_keys
      end
      @imagens = {}
    end

    def blocos
      return [] if @anexos.empty?
      raise invalido("Mande no máximo #{MAXIMO} arquivos por vez.") if @anexos.size > MAXIMO

      total = 0
      @anexos.flat_map do |anexo|
        nome = File.basename(anexo[:nome].to_s.strip).first(120).presence || 'arquivo'
        bytes = decodifica(anexo[:dados], nome)
        total += bytes.bytesize
        raise invalido('Os anexos juntos passam de 15 MB.') if total > TETO_DO_TOTAL

        bloco_de(nome, bytes)
      end
    end

    # Os nomes, para a conversa guardada mostrar o que foi anexado.
    # Os que voltam de uma pergunta anterior (`ja_enviado`, para o Claude reler) não se repetem na conversa.
    def self.nomes(anexos)
      Array(anexos).map { |a| (a.respond_to?(:to_unsafe_h) ? a.to_unsafe_h : a.to_h).with_indifferent_access }
                   .reject { |a| ActiveModel::Type::Boolean.new.cast(a[:ja_enviado]) }
                   .map { |a| File.basename(a[:nome].to_s) }
                   .reject(&:empty?)
    end

    private

    def invalido(mensagem)
      Responde::PerguntaInvalida.new(mensagem)
    end

    def decodifica(dados, nome)
      texto = dados.to_s.sub(/\Adata:[^,]*,/, '')
      raise invalido("O arquivo #{nome} veio vazio.") if texto.empty?

      Base64.strict_decode64(texto.delete("\n\r"))
    rescue ArgumentError
      raise invalido("O arquivo #{nome} veio corrompido.")
    end

    def bloco_de(nome, bytes)
      extensao = File.extname(nome).delete('.').downcase
      if (tipo = tipo_da_imagem(bytes))
        raise invalido("A imagem #{nome} passa de 5 MB.") if bytes.bytesize > TETO_DA_IMAGEM

        imagem_com_referencia(bytes, tipo, nome, "A imagem anexada #{nome}")
      elsif bytes.start_with?('%PDF-')
        raise invalido("O PDF #{nome} passa de 10 MB.") if bytes.bytesize > TETO_DO_PDF

        documento = { type: 'document', title: nome,
                      source: { type: 'base64', media_type: 'application/pdf', data: Base64.strict_encode64(bytes) } }
        fotos = ImagensDoPdf.new(bytes).jpegs.each_with_index.flat_map do |jpeg, i|
          imagem_com_referencia(jpeg, 'image/jpeg', nome, "A foto #{i + 1} de dentro do PDF #{nome}")
        end
        [documento, *fotos]
      elsif bytes.start_with?("PK\x03\x04".b) && extensao == 'xlsx'
        documento_de_texto(nome, Planilha.new(bytes).em_csv)
      elsif EXTENSOES_DE_TEXTO.include?(extensao)
        raise invalido("O arquivo #{nome} passa de 2 MB.") if bytes.bytesize > TETO_DO_TEXTO

        texto = bytes.dup.force_encoding('UTF-8')
        texto = bytes.dup.force_encoding('ISO-8859-1').encode('UTF-8') unless texto.valid_encoding?
        documento_de_texto(nome, texto)
      else
        raise invalido("Não sei ler #{nome}. Mande imagem (PNG, JPG, GIF, WebP), PDF, planilha (XLSX, CSV) ou texto.")
      end
    end

    def imagem_com_referencia(bytes, tipo, nome, descricao)
      n = @imagens.size + 1
      @imagens[n] = { bytes: bytes, tipo: tipo, nome: nome }
      [{ type: 'text', text: "#{descricao} é a `anexo:#{n}`. Para pô-la numa página da Wiki: `anexo:#{n}` no campo " \
                             "`image` (a capa) ou `![legenda](anexo:#{n})` no `content`." },
       { type: 'image', source: { type: 'base64', media_type: tipo, data: Base64.strict_encode64(bytes) } }]
    end

    def tipo_da_imagem(bytes)
      return 'image/webp' if bytes.start_with?('RIFF'.b) && bytes.byteslice(8, 4) == 'WEBP'.b

      IMAGENS.find { |assinatura, _| bytes.start_with?(assinatura) }&.last
    end

    def documento_de_texto(nome, texto)
      texto = texto.to_s.strip
      raise invalido("O arquivo #{nome} não tem texto.") if texto.empty?

      if texto.length > CARACTERES_POR_ARQUIVO
        texto = "#{texto.first(CARACTERES_POR_ARQUIVO)}\n[… cortado: o arquivo passa de #{CARACTERES_POR_ARQUIVO} caracteres]"
      end
      { type: 'document', title: nome, source: { type: 'text', media_type: 'text/plain', data: texto } }
    end

    # As fotos JPEG de dentro de um PDF, sem gem nova: cada objeto `/Subtype /Image` com `/Filter /DCTDecode` guarda o
    # JPEG cru no stream (o tamanho no `/Length`, direto ou indireto). Ficam de fora as miúdas (enfeites, < 120 px),
    # as em CMYK (o navegador mostra com as cores trocadas) e as que passam do teto; no máximo `MAXIMO`.
    class ImagensDoPdf
      MAXIMO = 12
      LADO_MINIMO = 120

      def initialize(bytes)
        @bytes = bytes.b
      end

      def jpegs
        achadas = []
        posicao = 0
        while achadas.size < MAXIMO && (m = /(?<!end)stream\r?\n/n.match(@bytes, posicao))
          inicio = m.end(0)
          dicionario = dicionario_antes(m.begin(0))
          tamanho = tamanho_do_stream(dicionario, inicio)
          break unless tamanho

          dados = @bytes.byteslice(inicio, tamanho)
          achadas << dados if foto?(dicionario, dados)
          posicao = inicio + tamanho
        end
        achadas
      end

      private

      # O dicionário do objeto: de `N G obj` até o `stream` (olha no máximo 4 KB para trás).
      def dicionario_antes(fim)
        comeco = [fim - 4096, 0].max
        trecho = @bytes.byteslice(comeco, fim - comeco)
        obj = trecho.rindex(/\d+\s+\d+\s+obj/n)
        obj ? trecho.byteslice(obj, trecho.bytesize - obj) : ''
      end

      def tamanho_do_stream(dicionario, inicio)
        if (m = %r{/Length\s+(\d+)\s+(\d+)\s+R}n.match(dicionario))
          valor = /(?:\A|[^\d])#{m[1]}\s+#{m[2]}\s+obj\s*(\d+)/n.match(@bytes)
          return valor[1].to_i if valor
        elsif (m = %r{/Length\s+(\d+)}n.match(dicionario))
          return m[1].to_i
        end
        fim = @bytes.index('endstream'.b, inicio)
        fim && (fim - inicio)
      end

      def foto?(dicionario, dados)
        return false unless dicionario.match?(%r{/Subtype\s*/Image}n) && dicionario.match?(%r{/DCTDecode}n)
        return false if dicionario.match?(%r{/DeviceCMYK}n)
        return false unless dados.start_with?("\xFF\xD8\xFF".b) && dados.bytesize <= TETO_DA_IMAGEM

        largura = dicionario[%r{/Width\s+(\d+)}n, 1].to_i
        altura = dicionario[%r{/Height\s+(\d+)}n, 1].to_i
        largura >= LADO_MINIMO && altura >= LADO_MINIMO
      end
    end

    # Uma planilha XLSX (um ZIP de XMLs) em CSV, aba por aba, sem gem nova: lê o diretório central do ZIP, abre só os
    # XMLs das abas, das strings e do livro (deflate pelo Zlib) e monta as linhas pela referência das células (A1, B1…).
    # Tetos contra arquivo malicioso: cada parte descompactada até `TETO_DA_PARTE`, no máximo `ABAS` abas e `LINHAS`.
    class Planilha
      TETO_DA_PARTE = 20.megabytes
      ABAS = 10
      LINHAS = 2_000

      def initialize(bytes)
        @bytes = bytes.b
      end

      def em_csv
        livro = xml('xl/workbook.xml')
        relacoes = xml('xl/_rels/workbook.xml.rels')
        alvos = relacoes.xpath('//Relationship').to_h { |r| [r['Id'], r['Target']] }
        livro.xpath('//sheet').first(ABAS).map do |aba|
          alvo = alvos[aba['id']].to_s.sub(%r{\A/?(xl/)?}, '')
          "## Aba: #{aba['name']}\n#{linhas_da_aba(xml("xl/#{alvo}"))}"
        end.join("\n\n")
      rescue Zlib::Error, KeyError, Nokogiri::XML::SyntaxError
        raise Responde::PerguntaInvalida, 'Não consegui abrir a planilha. Salve como XLSX ou CSV e mande de novo.'
      end

      private

      def linhas_da_aba(folha)
        folha.xpath('//sheetData/row').first(LINHAS).map do |linha|
          celulas = {}
          linha.xpath('c').each { |c| celulas[coluna(c['r'])] = valor(c) }
          next '' if celulas.empty?

          CSV.generate_line((0..celulas.keys.max).map { |i| celulas[i] }).chomp
        end.join("\n")
      end

      def valor(celula)
        bruto = celula.at_xpath('v')&.text
        case celula['t']
        when 's' then textos_compartilhados[bruto.to_i]
        when 'inlineStr' then celula.xpath('is//t').map(&:text).join
        when 'b' then bruto == '1' ? 'VERDADEIRO' : 'FALSO'
        else bruto
        end
      end

      def coluna(referencia)
        letras = referencia.to_s[/\A[A-Z]+/].to_s
        letras.each_char.reduce(0) { |soma, l| (soma * 26) + (l.ord - 64) } - 1
      end

      def textos_compartilhados
        @textos_compartilhados ||= begin
          documento = entradas.key?('xl/sharedStrings.xml') ? xml('xl/sharedStrings.xml') : nil
          documento ? documento.xpath('//si').map { |si| si.xpath('.//t').map(&:text).join } : []
        end
      end

      def xml(caminho)
        documento = Nokogiri::XML(conteudo(caminho)) { |config| config.strict.nonet }
        documento.remove_namespaces!
        documento
      end

      # O ZIP pelo diretório central (o fim do arquivo diz onde ele começa).
      def entradas
        @entradas ||= begin
          fim = @bytes.rindex("PK\x05\x06".b) or raise KeyError, 'sem diretório'
          quantas, _tamanho, inicio = @bytes.byteslice(fim + 10, 10).unpack('vVV')
          posicao = inicio
          quantas.times.to_h do
            raise KeyError, 'diretório quebrado' unless @bytes.byteslice(posicao, 4) == "PK\x01\x02".b

            metodo, = @bytes.byteslice(posicao + 10, 2).unpack('v')
            compactado, descompactado, tam_nome, tam_extra, tam_comentario = @bytes.byteslice(posicao + 20, 14).unpack('VVvvv')
            local, = @bytes.byteslice(posicao + 42, 4).unpack('V')
            nome = @bytes.byteslice(posicao + 46, tam_nome).force_encoding('UTF-8')
            posicao += 46 + tam_nome + tam_extra + tam_comentario
            [nome, { metodo: metodo, compactado: compactado, descompactado: descompactado, local: local }]
          end
        end
      end

      def conteudo(caminho)
        entrada = entradas.fetch(caminho)
        raise KeyError, 'parte grande demais' if entrada[:descompactado] > TETO_DA_PARTE

        tam_nome, tam_extra = @bytes.byteslice(entrada[:local] + 26, 4).unpack('vv')
        dados = @bytes.byteslice(entrada[:local] + 30 + tam_nome + tam_extra, entrada[:compactado])
        return dados if entrada[:metodo].zero?
        raise KeyError, 'compressão desconhecida' unless entrada[:metodo] == 8

        inflador = Zlib::Inflate.new(-Zlib::MAX_WBITS)
        saida = +''
        inflador.inflate(dados) do |pedaco|
          saida << pedaco
          raise KeyError, 'parte grande demais' if saida.bytesize > TETO_DA_PARTE
        end
        saida
      ensure
        inflador&.close
      end
    end
  end
end
