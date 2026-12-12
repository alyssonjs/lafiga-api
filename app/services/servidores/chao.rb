# frozen_string_literal: true

module Servidores
  # O CHÃO DO GERADOR no servidor (DD-153): o gerador do mundo roda no navegador, então o servidor só conhece a água, a
  # zona e a colisão de um bloco quando a página do DONO as manda. Ela pede as `assinaturas` do que o servidor tem, compara
  # com o mundo dela (a semente + o documento do mapa, os lagos do editor inclusos) e manda só os blocos que diferem, em
  # levas (`grava!`). O terreno muda e os objetos do bloco (os coletáveis, a fogueira) ficam (`MapaBlocos::Grava`); o
  # formato é o do `mapa_blocos.json`, conferido pelo `MapaBloco`. Com o chão, o servidor semeia os coletáveis (DD-154).
  module Chao
    module_function

    class Invalido < StandardError; end

    # quantos blocos por leva (~13 kB cada em base64)
    LEVA = 16
    # a ordem das grades na assinatura: a alfabética, a mesma do front (`chaoDoServidor.ts`)
    ORDEM = MapaBloco::NOMES_DAS_GRADES.sort.freeze

    # a assinatura do terreno de um bloco: o SHA-256 das grades em base64, na `ORDEM`, separadas por "|"
    def assinatura(grades)
      Digest::SHA256.hexdigest(ORDEM.map { |nome| grades.to_h[nome].to_s }.join('|'))
    end

    # { "bc,bl" => assinatura } dos blocos que o mapa já tem
    def assinaturas(mapa)
      mapa.mapa_blocos.pluck(:bc, :bl, :terreno).to_h { |bc, bl, terreno| ["#{bc},#{bl}", assinatura(terreno.to_h['grades'])] }
    end

    # grava o terreno de uma leva [{ 'bc', 'bl', 'grades' }] → [MapaBlocos::Grava::Resultado]. `versoes`: as do gerador
    # e dos biomas de quem gerou (a semente é a do servidor, não a do cliente)
    # Com o chão, os RECURSOS (DD-154): os blocos que chegam são semeados uma vez (`Servidores::Recursos`), e a `entrada`
    # (a célula onde o sobrevivente nasce, do gerador) marca a clareira da primeira noite. → [resultados, semeados]
    def grava!(mapa, blocos, ator:, versoes: {}, entrada: nil)
      raise Invalido, "a leva deve ter de 1 a #{LEVA} blocos" unless blocos.is_a?(Array) && blocos.size.between?(1, LEVA)

      lista = blocos.map { |b| item(mapa, b) }
      geracao = versoes.to_h.slice('versao_do_gerador', 'versao_dos_biomas').compact.merge('semente' => mapa.semente)
      resultados = MapaBlocos::Grava.varios(mapa, lista, ator: ator, geracao: geracao)
      Recursos.guarda_a_entrada!(mapa, entrada)
      [resultados, Recursos.semeia!(mapa, lista.map { |i| [i[:bc], i[:bl]] }, ator: ator)]
    end

    def item(mapa, bloco)
      bc = Integer(bloco['bc'].to_s, 10)
      bl = Integer(bloco['bl'].to_s, 10)
      dentro = bc >= 0 && bl >= 0 && bc * MapaBloco::LADO < mapa.width && bl * MapaBloco::LADO < mapa.height
      raise Invalido, "o bloco #{bc},#{bl} está fora do mapa" unless dentro
      raise Invalido, 'cada bloco leva as grades' unless bloco['grades'].is_a?(Hash)

      { bc: bc, bl: bl, terreno: { 'grades' => bloco['grades'] } }
    rescue ArgumentError, TypeError
      raise Invalido, 'cada bloco precisa de bc e bl inteiros'
    end
  end
end
