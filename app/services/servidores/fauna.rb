# frozen_string_literal: true

module Servidores
  # A FAUNA PELOS TERRITÓRIOS (doc 52 C1.3): cada bloco com chão ganha, uma vez, os bichos dos territórios cujo centro cai
  # nele (`Sobreviventes::PopulacaoDaFauna`, a mesma conta do gerador do front). O território semeia a CAPACIDADE (o bando
  # máximo × o maior fator do ano) nas células livres mais perto do centro, até `RAIO_DA_TOCA` e dentro do bloco; quem está
  # à vista num minuto é da população (o índice < quantos, fora da hibernação). O bicho guarda o `territorio` [gx, gy] e o
  # `indice`. Os bichos do anel (`Recursos.semeia_os_bichos!`) ficam como estão.
  #
  # Os mundos que já existem não reenviam o chão: o relógio (`tique!`, na pista rápida) semeia os blocos que faltam dos
  # mapas com gente; `fauna_blocos` no `mapa.recursos` marca os feitos.
  module Fauna
    module_function

    RAIO_DA_TOCA = 6
    # quantos blocos por tique, para a pista rápida não travar num mundo grande
    BLOCOS_POR_TIQUE = 24

    def tique!(agora:)
      Bichos.mapas_online(agora: agora).sum do |mapa|
        pendentes(mapa).empty? ? 0 : mapa.with_lock { semeia!(mapa, limite: BLOCOS_POR_TIQUE) }
      end
    end

    # [[bc, bl]] dos blocos com chão ainda sem a fauna (só as chaves: o terreno não se carrega à toa)
    def pendentes(mapa)
      feitos = (mapa.recursos['fauna_blocos'] || []).to_set
      mapa.mapa_blocos.where.not(recursos_versao: nil).pluck(:bc, :bl).reject { |bc, bl| feitos.include?("#{bc},#{bl}") }.sort_by(&:reverse)
    end

    # semeia os blocos com chão que ainda não foram → quantos bichos entraram
    def semeia!(mapa, ator: nil, limite: nil)
      chaves = pendentes(mapa)
      chaves = chaves.first(limite) if limite
      return 0 if chaves.empty?

      feitos = (mapa.recursos['fauna_blocos'] || []).to_set
      pendentes = mapa.mapa_blocos.lock.where(bc: chaves.map(&:first).uniq, bl: chaves.map(&:last).uniq)
                      .select { |b| chaves.include?([b.bc, b.bl]) }.sort_by { |b| [b.bl, b.bc] }
      semente = mapa.semente.to_i
      postos = pendentes.sum do |bloco|
        n = semeia_o_bloco!(bloco, semente, ator)
        feitos << "#{bloco.bc},#{bloco.bl}"
        n
      end
      mapa.update!(recursos: mapa.recursos.merge('fauna_blocos' => feitos.to_a.sort))
      postos
    end

    def semeia_o_bloco!(bloco, semente, ator)
      g = Recursos.grades(bloco)
      zonas = Base64.strict_decode64(bloco.terreno.dig('grades', 'zona').to_s)
      ids = bloco.objetos.to_set { |o| o['id'] }
      novos = []
      territorios_do_bloco(bloco, semente, zonas, g).each do |especie, gx, gy, col, lin|
        regra = Sobreviventes::Caca.especie(especie)
        tocas(bloco, g, col, lin).first(Sobreviventes::PopulacaoDaFauna.capacidade(especie)).each_with_index do |c, k|
          id = "bicho-#{especie}-t#{gx}-#{gy}-#{k}"
          next if ids.include?(id)

          novos << Sobreviventes::CacaNoMundo.novo_bicho(especie, c.col, c.lin, regra)
                                             .merge('id' => id, 'territorio' => [gx, gy], 'indice' => k)
          g['ocupadas'] << [c.col, c.lin]
        end
      end
      Recursos.grava!(bloco, novos, ator)
      novos.size
    end

    # [[especie, gx, gy, col, lin]] dos territórios com o centro neste bloco (a zona da ficha, fora da água)
    def territorios_do_bloco(bloco, semente, zonas, g)
      x0 = bloco.bc * MapaBloco::LADO
      y0 = bloco.bl * MapaBloco::LADO
      Sobreviventes::PopulacaoDaFauna.com_territorio.sort.flat_map do |especie, regra|
        lado = Sobreviventes::PopulacaoDaFauna.lado(especie)
        gxs = (x0.div(lado))..((x0 + bloco.colunas - 1).div(lado))
        gys = (y0.div(lado))..((y0 + bloco.linhas - 1).div(lado))
        gys.flat_map do |gy|
          gxs.filter_map do |gx|
            col, lin = Sobreviventes::PopulacaoDaFauna.candidato(especie, gx, gy, semente)
            x = col - x0
            y = lin - y0
            next unless x.between?(0, bloco.colunas - 1) && y.between?(0, bloco.linhas - 1)

            i = y * bloco.colunas + x
            next unless g['agua'].getbyte(i).to_i.zero?
            next unless regra.dig('territorio', 'zonas').include?(Recursos::VOCAB['zona'][zonas.getbyte(i).to_i])

            [especie, gx, gy, col, lin]
          end
        end
      end
    end

    # as células livres do bloco até RAIO_DA_TOCA do centro, da mais perto à mais longe (o empate pela célula)
    def tocas(bloco, g, col, lin)
      r = RAIO_DA_TOCA
      x0 = bloco.bc * MapaBloco::LADO
      y0 = bloco.bl * MapaBloco::LADO
      ((lin - r)..(lin + r)).flat_map do |l|
        ((col - r)..(col + r)).filter_map do |c|
          next unless (c - x0).between?(0, bloco.colunas - 1) && (l - y0).between?(0, bloco.linhas - 1)
          next if (c - col)**2 + (l - lin)**2 > r * r

          celula = Recursos::Celula.new(c, l, nil)
          celula if Recursos.livre?(bloco, g, celula)
        end
      end.sort_by { |c| [(c.col - col)**2 + (c.lin - lin)**2, c.lin, c.col] }
    end
  end
end
