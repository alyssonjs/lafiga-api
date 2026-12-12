# frozen_string_literal: true

require 'rails_helper'

# A fogueira e o abrigo no mundo (L1.13; `sobrevivencia.md` §4.5, §4.10, §4.11 e §4.13): o kit no bloco, acender,
# alimentar e apagar, o fim do combustível e o clima pela agenda, o abrigo, a hora gelada pela térmica e o frio no fim do
# descanso. O critério do roadmap: acender, aquecer na luz plena (a faixa sobe), chover forte → apaga; dormir no frio →
# o teste no fim do descanso.
RSpec.describe Sobreviventes::Acampamento do
  include ActiveSupport::Testing::TimeHelpers

  # o dia 240 (o 1º do outono), às 2h, no fator 40: 1 min de jogo = 1,5 s real
  let(:m0)     { 345_720 }
  let(:inicio) { Time.utc(2026, 10, 9, 12) }
  let(:group)  { create(:group) }
  let!(:mundo) { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: m0, fator: 40) }
  let(:vila)   { create(:vila, group: group) }
  let!(:ana)   { create(:sobrevivente, vila: vila, nome: 'Ana') }
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let!(:bloco) { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }

  # Os d20 da fonte `hmac` saem desta fila, na ordem; vazia, a fonte rola de verdade.
  let(:fila) { [] }
  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  # a hora real do minuto de jogo, em segundos inteiros (o `travel_to` corta a fração), arredondada para cima
  def real(minuto)
    inicio + (((minuto - m0) * 3) + 1).div(2).seconds
  end

  def corre!(minuto)
    r = travel_to(real(minuto)) { Mundo::Avanca.call(mundo, agora: Time.current) }
    expect(r.erro).to be_nil
    vila.reload
    r
  end

  def fogueira_no_bloco(col = 5, lin = 5)
    bloco.reload.objetos.find { |o| o['peca'] == 'fogueira_apagada' && o['col'] == col && o['lin'] == lin }
  end

  def poe_a_fogueira!(col: 5, lin: 5, minuto: m0)
    Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
    described_class.coloca!(ana, mapa: mapa, col: col, lin: lin, item: 'fogueira-montada', minuto: minuto)
  end

  def acende!(minuto, col: 5, lin: 5)
    described_class.acende!(ana, mapa: mapa, col: col, lin: lin, minuto: minuto, mundo: mundo, vila: vila)
  end

  describe 'o kit no bloco' do
    it 'a fogueira montada sai do inventário e vira peça (apagada, 3 h); a coifa vai sobre; a célula ocupada recusa' do
      Sobreviventes::Inventario.adiciona!(ana, 'coifa-de-gravetos' => 2)
      feito = poe_a_fogueira!
      expect(feito[:peca]).to include('id' => 'peca-fogueira_apagada-5-5', 'tipo' => 'peca', 'peca' => 'fogueira_apagada',
                                      'acesa' => false, 'coifa' => false, 'combustivel_min' => 180, 'posta_em' => m0,
                                      'posta_por' => ana.id)
      expect(feito[:bloco]).to eq(bc: 0, bl: 0, versao: 2)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('coifa-de-gravetos' => 2)

      described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'coifa-de-gravetos', minuto: m0)
      expect(fogueira_no_bloco).to include('coifa' => true)
      expect { described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'coifa-de-gravetos', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'a fogueira já tem coifa')
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('coifa-de-gravetos' => 1)

      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      expect { described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'fogueira-montada', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, /já há uma peça aqui/)
      expect { described_class.coloca!(ana, mapa: mapa, col: 9, lin: 9, item: 'graveto', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'não há esse item no inventário')
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to include('fogueira-montada' => 1)
    end

    it 'não se monta na água nem na parede, nem fora do mapa' do
      grades = bloco.terreno.deep_dup
      %w[agua colisao].each do |nome|
        bytes = Base64.strict_decode64(grades['grades'][nome]).bytes
        valor = nome == 'agua' ? 'riacho' : 'parede'
        bytes[(4 * bloco.colunas) + (nome == 'agua' ? 3 : 6)] = MapaBloco::VOCABULARIO_DAS_GRADES[nome].index(valor)
        grades['grades'][nome] = Base64.strict_encode64(bytes.pack('C*'))
      end
      bloco.update!(terreno: grades)
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      coloca = ->(col, lin) { described_class.coloca!(ana, mapa: mapa, col: col, lin: lin, item: 'fogueira-montada', minuto: m0) }
      expect { coloca.call(3, 4) }.to raise_error(Sobreviventes::Coleta::Recusa, 'não se monta na água')
      expect { coloca.call(6, 4) }.to raise_error(Sobreviventes::Coleta::Recusa, 'o chão está ocupado')
      expect { coloca.call(120, 4) }.to raise_error(Sobreviventes::Coleta::Recusa, 'fora do mapa')
    end

    it 'o alpendre ocupa 2 colunas a partir do pé; as camas vão sobre, até os lugares' do
      Sobreviventes::Inventario.adiciona!(ana, 'alpendre-de-galhos' => 1, 'cama-de-folhas' => 3, 'fogueira-montada' => 1)
      feito = described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'alpendre-de-galhos', minuto: m0)
      expect(feito[:peca]).to include('peca' => 'alpendre', 'lugares' => 2, 'faixas' => 1, 'colunas' => 2, 'linhas' => 1,
                                      'camas' => 0)
      expect { described_class.coloca!(ana, mapa: mapa, col: 11, lin: 5, item: 'fogueira-montada', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, /já há uma peça aqui \(alpendre\)/)

      2.times { described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'cama-de-folhas', minuto: m0) }
      expect { described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'cama-de-folhas', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o alpendre já tem uma cama por lugar')
      expect(bloco.reload.objetos.find { |o| o['peca'] == 'alpendre' }['camas']).to eq(2)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to include('cama-de-folhas' => 1)
    end

    it 'confere o de pé DENTRO da trava (a correção do L1.12 vale aqui)' do
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      Sobrevivente.find(ana.id).update!(pv: 0, caido_em: m0)
      expect { described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'fogueira-montada', minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o sobrevivente não está de pé')
      expect(bloco.reload.objetos).to eq([])
    end
  end

  describe 'acender, aquecer e a chuva forte (o critério do roadmap)' do
    before do
      poe_a_fogueira!
      Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1) # a ferramenta de acender (DD-114)
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 7, 'lin' => 6 }) # dx 2, dy 1: na luz plena
    end

    it 'sem a lasca no inventário recusa e o dado nem rola; com ela acende, e a lasca não se gasta (DD-114)' do
      Sobreviventes::Inventario.tira!(ana, 'lasca-de-pedra' => 1)
      rolagens = Dados::Rolagem.count
      expect { acende!(m0) }.to raise_error(Sobreviventes::Coleta::Recusa, 'falta a lasca de pedra no inventário para acender')
      expect(Dados::Rolagem.count).to eq(rolagens)
      expect(fogueira_no_bloco).to include('acesa' => false)

      Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
      fila.push(9) # 9 + SAB 1 + Sobrevivência 2 = 12 ≥ CD 10: a regra de sempre
      acendeu = acende!(m0 + 1)
      expect(acendeu).to include(acendeu: true)
      expect(acendeu[:teste]).to include('cd' => 10, 'total' => 12)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lasca-de-pedra' => 1)
    end

    it 'acende por SAB CD 10, a faixa sobe na luz plena e a chuva forte a apaga' do
      expect(described_class.faixa_de(ana, vila: vila, minuto: m0)).to include('base' => 'fria', 'faixa' => 'fria',
                                                                               'ao_fogo' => false)

      fila.push(6) # 6 + SAB 1 + Sobrevivência 2 = 9: falha
      falhou = acende!(m0)
      expect(falhou).to include(acendeu: false)
      expect(falhou[:teste]).to include('natural' => 6, 'total' => 9, 'cd' => 10, 'molhada' => false)
      expect(fogueira_no_bloco).to include('acesa' => false)
      # a mesma tentativa (10 s reais = 7 min) rola o MESMO dado
      expect(acende!(m0 + 1)[:teste]['rolagem_id']).to eq(falhou[:teste]['rolagem_id'])

      fila.push(7)
      m = m0 + 7
      acendeu = acende!(m)
      expect(acendeu).to include(acendeu: true)
      expect(acendeu[:fogueira]).to include('acesa' => true, 'desde' => m, 'combustivel_min' => 180, 'apaga_em' => m + 180)
      expect(mundo.eventos.find_by(tipo: 'fogueira_apaga').chave)
        .to eq("fogueira_apaga:mapa-#{mapa.id}:b-0-0:peca-fogueira_apagada-5-5:min-#{m + 180}")

      quente = described_class.faixa_de(ana.reload, vila: vila, minuto: m + 1)
      expect(quente).to include('base' => 'fria', 'faixa' => 'fresca', 'ao_fogo' => true, 'correcao' => 1)
      expect(quente['partes']).to include('fogueira' => 1)
      expect { acende!(m + 8) }.to raise_error(Sobreviventes::Coleta::Recusa, 'a fogueira já está acesa')

      # longe da luz plena (5 células ao lado) a fogueira não aquece
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 10, 'lin' => 5 })
      expect(described_class.faixa_de(ana, vila: vila, minuto: m + 1)).to include('faixa' => 'fria', 'ao_fogo' => false)
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 7, 'lin' => 6 })

      # a chuva forte, pela agenda, apaga a fogueira sem coifa; a Ana fica molhada
      chuva = m + 20
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: chuva, chuva: 'forte', duracao_min: 60)
      corre!(chuva)
      expect(fogueira_no_bloco).to include('acesa' => false, 'combustivel_min' => 160)
      expect(fogueira_no_bloco).not_to have_key('apaga_em')
      expect(vila.reload.clima).to eq('chuva' => 'forte', 'vento_forte' => false, 'desde' => chuva, 'ate' => chuva + 60)
      molhada = described_class.faixa_de(ana.reload, vila: vila, minuto: chuva + 1)
      expect(molhada).to include('chuva' => 'forte', 'molhado' => true, 'faixa' => 'gelada', 'ao_fogo' => false)
      expect { acende!(chuva + 1) }.to raise_error(Sobreviventes::Coleta::Recusa, 'a chuva forte apaga a fogueira sem coifa')

      # o fim da chuva: a lenha e a Ana secando 1 h ao ar livre
      corre!(chuva + 60)
      expect(vila.reload.clima).to eq('chuva' => 'nenhuma', 'vento_forte' => false, 'desde' => chuva + 60)
      expect(fogueira_no_bloco).to include('molhada_ate' => chuva + 120)
      expect(ana.reload.molhado_ate).to eq(chuva + 120)

      # a lenha molhada acende com CD 15; acesa, a Ana seca em 10 min ao fogo
      fila.push(11) # 11 + 3 = 14 < 15
      expect(acende!(chuva + 61)[:teste]).to include('cd' => 15, 'molhada' => true, 'total' => 14)
      fila.push(12)
      expect(acende!(chuva + 61 + 7)[:fogueira]).not_to have_key('molhada_ate')
      seca = described_class.seca!(ana.reload, vila: vila, minuto: chuva + 70)
      expect(ana.reload.molhado_ate).to eq(chuva + 80)
      expect(seca).to include('molhado' => true, 'ao_fogo' => true)
    end

    it 'com coifa, a chuva forte não apaga' do
      Sobreviventes::Inventario.adiciona!(ana, 'coifa-de-gravetos' => 1)
      described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'coifa-de-gravetos', minuto: m0)
      fila.push(15)
      acende!(m0)
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0 + 10, chuva: 'forte')
      corre!(m0 + 10)
      expect(fogueira_no_bloco).to include('acesa' => true, 'apaga_em' => m0 + 180)
      expect(mundo.eventos.find_by(tipo: 'clima').resultado).to include('apagadas' => [], 'molhadas' => [])
    end

    it 'queima até o fim pela agenda; alimentar estica o fim e o evento velho não faz nada' do
      Sobreviventes::Inventario.adiciona!(ana, 'lenha' => 1, 'graveto' => 3)
      fila.push(18)
      acende!(m0)
      feito = described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 3, lenha: 1, minuto: m0 + 60, mundo: mundo)
      expect(feito[:gastou]).to eq('lenha' => 1, 'graveto' => 3)
      expect(feito[:fogueira]).to include('combustivel_min' => 330, 'desde' => m0 + 60, 'apaga_em' => m0 + 390)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lasca-de-pedra' => 1)

      corre!(m0 + 180) # o fim velho vence e vê o apaga_em mudado
      expect(mundo.eventos.find_by(minuto: m0 + 180, tipo: 'fogueira_apaga').resultado).to include('fim' => 'ja_mudou')
      expect(fogueira_no_bloco).to include('acesa' => true)

      corre!(m0 + 390)
      expect(mundo.eventos.find_by(minuto: m0 + 390, tipo: 'fogueira_apaga').resultado).to include('fim' => 'apagou')
      expect(fogueira_no_bloco).to include('acesa' => false, 'combustivel_min' => 0)
      expect { acende!(m0 + 391) }.to raise_error(Sobreviventes::Coleta::Recusa, /não tem combustível/)
    end

    # a revisão às cegas do L1.13 (defeito 2): a fogueira vencida com o `fogueira_apaga` ainda na agenda
    it 'alimentar a fogueira que já devia ter apagado (o fim ainda não corrido): ela está apagada e guarda a lenha' do
      fila.push(18)
      acende!(m0) # apaga em m0 + 180
      Sobreviventes::Inventario.adiciona!(ana, 'lenha' => 1)
      feito = described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 0, lenha: 1, minuto: m0 + 200, mundo: mundo)
      expect(feito[:fogueira]).to include('acesa' => false, 'combustivel_min' => 120)
      expect(feito[:fogueira]).not_to include('apaga_em')
      corre!(m0 + 200) # o fim velho (m0 + 180) corre agora e não faz nada
      expect(fogueira_no_bloco).to include('acesa' => false, 'combustivel_min' => 120)
      fila.push(15)
      expect(acende!(m0 + 201)[:fogueira]).to include('acesa' => true, 'apaga_em' => m0 + 321)
    end

    it 'alimentar recusa o que falta e a fogueira cheia; apagar à mão guarda o resto' do
      expect { described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 2, lenha: 0, minuto: m0, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'falta 2 graveto')
      Sobreviventes::Inventario.adiciona!(ana, 'lenha' => 5)
      described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 0, lenha: 5, minuto: m0, mundo: mundo)
      expect(fogueira_no_bloco).to include('acesa' => false, 'combustivel_min' => 540)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lasca-de-pedra' => 1, 'lenha' => 2)
      Sobreviventes::Inventario.adiciona!(ana, 'graveto' => 3)
      described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 3, lenha: 0, minuto: m0, mundo: mundo)
      expect(fogueira_no_bloco).to include('combustivel_min' => 600)
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('lasca-de-pedra' => 1, 'lenha' => 2, 'graveto' => 1)
      expect { described_class.alimenta!(ana, mapa: mapa, col: 5, lin: 5, graveto: 1, lenha: 0, minuto: m0, mundo: mundo) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'a fogueira está cheia (até 10 h)')

      expect { described_class.apaga!(ana, mapa: mapa, col: 5, lin: 5, minuto: m0) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'a fogueira já está apagada')
      fila.push(20)
      acende!(m0)
      described_class.apaga!(ana, mapa: mapa, col: 5, lin: 5, minuto: m0 + 100)
      expect(fogueira_no_bloco).to include('acesa' => false, 'combustivel_min' => 500)
      corre!(m0 + 600) # o fim marcado não apaga de novo
      expect(mundo.eventos.find_by(tipo: 'fogueira_apaga').resultado).to include('fim' => 'ja_mudou')
    end
  end

  describe 'o abrigo' do
    let!(:bruno) { create(:sobrevivente, vila: vila, user: create(:user), nome: 'Bruno') }
    let!(:caio)  { create(:sobrevivente, vila: vila, user: create(:user), nome: 'Caio') }

    before do
      Sobreviventes::Inventario.adiciona!(ana, 'alpendre-de-galhos' => 1, 'cama-de-folhas' => 1)
      described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'alpendre-de-galhos', minuto: m0)
    end

    def abriga!(quem)
      described_class.abriga!(quem, mapa: mapa, col: 10, lin: 5, minuto: m0, vila: vila)
    end

    it 'cabem 2; o alpendre dá +1, a cama +1 só para quem dorme nela; sair da pegada sai do abrigo' do
      abriga!(ana)
      abriga!(bruno)
      expect { abriga!(caio) }.to raise_error(Sobreviventes::Coleta::Recusa, 'o alpendre está cheio')
      expect(abriga!(ana)).to include('abrigado' => true, 'faixa' => 'fresca') # entrar de novo não conta dois lugares

      described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'cama-de-folhas', minuto: m0)
      Sobreviventes::Descanso.deita!(ana.reload, minuto: m0)
      Sobreviventes::Descanso.deita!(bruno.reload, minuto: m0)
      expect(described_class.faixa_de(ana.reload, vila: vila, minuto: m0)).to include('faixa' => 'amena', 'correcao' => 2)
      expect(described_class.faixa_de(bruno.reload, vila: vila, minuto: m0)).to include('faixa' => 'fresca', 'correcao' => 1)

      api = described_class.para_api(ana, vila: vila, mundo: mundo, minuto: m0)
      expect(api[:abrigo]).to include('lugares' => 2, 'camas' => 1, 'ocupantes' => [ana.id, bruno.id])

      # a outra célula da pegada ainda é o alpendre; a de fora não
      described_class.posiciona!(bruno, mapa: mapa, col: 11, lin: 5, minuto: m0, vila: vila)
      expect(bruno.reload.abrigo).to be_present
      described_class.posiciona!(bruno, mapa: mapa, col: 12, lin: 5, minuto: m0, vila: vila)
      expect(bruno.reload.abrigo).to be_nil
      abriga!(caio)
      described_class.sai_do_abrigo!(caio, minuto: m0, vila: vila)
      expect(caio.reload.abrigo).to be_nil
    end

    it 'no abrigo a chuva não molha, e quem entra molhado seca em 10 min' do
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'fraca')
      corre!(m0)
      fora = described_class.faixa_de(bruno, vila: vila, minuto: m0 + 1)
      expect(fora).to include('molhado' => true, 'faixa' => 'gelada')
      bruno.update!(molhado_ate: m0 + 60)
      abriga!(bruno)
      expect(bruno.reload.molhado_ate).to eq(m0 + 10)
      expect(described_class.faixa_de(bruno, vila: vila, minuto: m0 + 10)).to include('molhado' => false, 'faixa' => 'fresca')
    end

    # a revisão às cegas do L1.13 (defeito 3): o abrigo era gravado antes de se ver o molhado
    it 'quem entra molhado só pela chuva (sem prazo gravado) segue molhado 10 min no abrigo' do
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'fraca')
      corre!(m0)
      expect(bruno.reload.molhado_ate).to be_nil
      expect(described_class.faixa_de(bruno, vila: vila, minuto: m0)).to include('molhado' => true)
      abriga!(bruno)
      expect(bruno.reload.molhado_ate).to eq(m0 + 10)
      expect(described_class.faixa_de(bruno, vila: vila, minuto: m0 + 5)).to include('molhado' => true, 'abrigado' => true)
      expect(described_class.faixa_de(bruno, vila: vila, minuto: m0 + 10)).to include('molhado' => false)
    end

    # a revisão às cegas do L1.13 (defeito 5): a cama era reatribuída pelos que ainda estavam deitados
    it 'uma cama e dois deitados: quem dormiu sem ela fecha o descanso sem ela, mesmo depois que a outra acorda' do
      described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'cama-de-folhas', minuto: m0)
      abriga!(ana)
      abriga!(bruno)
      # deitam às 20h da véspera; a virada das 4h fecha os dois descansos, em ordem de id (a Ana primeiro)
      Sobreviventes::Descanso.deita!(ana.reload, minuto: m0 - 360)
      Sobreviventes::Descanso.deita!(bruno.reload, minuto: m0 - 360)
      Mundo::Agenda::ViradaDoDia.marca_a_proxima(mundo, vila, m0)
      corre!(m0 + 120)
      virada = mundo.eventos.find_by!(tipo: 'virada_do_dia', minuto: m0 + 120).resultado['sobreviventes']
      expect(virada[ana.id.to_s]['frio_no_descanso']).to include('correcao' => 2, 'faixa' => 'amena')
      expect(virada[bruno.id.to_s]['frio_no_descanso']).to include('correcao' => 1, 'faixa' => 'fresca')
    end

    it 'o vento forte esfria também no abrigo' do
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'nenhuma', vento_forte: true)
      corre!(m0)
      abriga!(ana)
      expect(described_class.faixa_de(ana.reload, vila: vila, minuto: m0)).to include('faixa' => 'fria', 'correcao' => 0)
    end
  end

  describe 'o clima pela agenda' do
    it 'um clima novo antes do fim do velho: o fim velho não faz nada' do
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'fraca', duracao_min: 60)
      corre!(m0)
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0 + 30, chuva: 'forte', duracao_min: 120)
      corre!(m0 + 60)
      expect(vila.reload.clima).to include('chuva' => 'forte', 'desde' => m0 + 30, 'ate' => m0 + 150)
      fim_velho = mundo.eventos.find_by(chave: Mundo::Agenda::Clima.chave(vila.id, m0 + 60, "fim-de-#{m0}"))
      expect(fim_velho.resultado).to include('ignorado' => 'outro clima')
    end

    it 'a chuva desconhecida e a duração inválida não se marcam' do
      expect { Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'granizo') }.to raise_error(ArgumentError)
      expect { Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'fraca', duracao_min: 0) }.to raise_error(ArgumentError)
    end
  end

  describe 'a hora gelada pela térmica' do
    # o inverno às 2h: a base GELADA
    let(:m0) { 518_520 }

    it 'cobra pela faixa de cada um (a fogueira tira da GELADA) e marca a hora seguinte' do
      bruno = create(:sobrevivente, vila: vila, user: create(:user), nome: 'Bruno')
      poe_a_fogueira!
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 5, 'lin' => 6 })
      bruno.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 30, 'lin' => 30 })
      Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
      fila.push(19)
      acende!(m0)
      Mundo::Agenda::HoraGelada.marca_a_proxima(mundo, vila, m0)
      [ana, bruno].each { |s| s.update!(batimento_em: real(m0 + 60)) }

      fila.push(4) # o CON do Bruno: 4 + 0 < 10
      corre!(m0 + 60)
      resultado = mundo.eventos.find_by!(chave: Mundo::Agenda::HoraGelada.chave(vila.id, m0 + 60)).resultado
      expect(resultado.dig('sobreviventes', ana.id.to_s)).to include('cobra' => true, 'base' => 'gelada', 'faixa' => 'fria',
                                                                     'teste' => nil, 'exaustao' => 0)
      expect(resultado.dig('sobreviventes', ana.id.to_s, 'partes')).to include('fogueira' => 1)
      expect(resultado.dig('sobreviventes', bruno.id.to_s)).to include('cobra' => true, 'faixa' => 'gelada', 'exaustao' => 1)
      expect(mundo.eventos.where(tipo: 'hora_gelada', minuto: m0 + 120)).to exist
    end

    it 'ninguém online: não marca a seguinte' do
      Mundo::Agenda::HoraGelada.marca_a_proxima(mundo, vila, m0)
      corre!(m0 + 60)
      expect(mundo.eventos.where(tipo: 'hora_gelada', minuto: m0 + 120)).not_to exist
    end
  end

  # A revisão do L1.9 (achado 5): o fim da chuva e a hora gelada no MESMO minuto. Às 3h do outono (a base FRIA), quem
  # ficou na chuva até as 3h está molhado: GELADA, CON CD 10. A cobrança não pode depender de quem se marcou primeiro.
  describe 'o fim da chuva e a hora gelada no mesmo minuto' do
    [true, false].each do |gelada_primeiro|
      it "REGRESSAO: a hora gelada lê o fim da chuva (#{gelada_primeiro ? 'a hora gelada' : 'a chuva'} marcada primeiro)" do
        Mundo::Agenda::HoraGelada.marca_a_proxima(mundo, vila, m0) if gelada_primeiro
        Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0, chuva: 'fraca', duracao_min: 60)
        corre!(m0)
        Mundo::Agenda::HoraGelada.marca_a_proxima(mundo, vila, m0) unless gelada_primeiro
        ana.update!(batimento_em: real(m0 + 60))

        fila.push(15)
        corre!(m0 + 60)
        r = mundo.eventos.find_by!(chave: Mundo::Agenda::HoraGelada.chave(vila.id, m0 + 60)).resultado
        expect(r.dig('sobreviventes', ana.id.to_s)).to include('cobra' => true, 'base' => 'fria', 'molhado' => true,
                                                               'faixa' => 'gelada')
        expect(r.dig('sobreviventes', ana.id.to_s, 'teste')).to include('cd' => 10)
      end
    end
  end

  describe 'dormir no frio: o teste no fim do descanso' do
    # deita às 22h do outono (fria a noite toda); o descanso fecha às 6h
    let(:deitou) { m0 - 240 }
    let(:fim) { deitou + 480 }

    before { Sobreviventes::Descanso.deita!(ana, minuto: deitou) }

    it 'em FRIA, CON CD 10: passar conta' do
      fila.push(10)
      feito = Sobreviventes::Descanso.levanta!(ana.reload, minuto: fim, mundo: mundo)
      expect(feito).to include('fechou' => true)
      expect(feito['frio']).to include('pede' => true, 'cd' => 10, 'conta' => true, 'base' => 'fria', 'faixa' => 'fria')
      expect(feito['frio']['teste']).to include('natural' => 10, 'chave' => "descanso:frio:sob-#{ana.id}:deitado-#{deitou}")
    end

    it 'falhar: o descanso não conta (sem exaustão por isso) e ela acorda' do
      ana.update!(exaustao: 2)
      fila.push(13) # 13 + CON 0 − 4 (exaustão 2) = 9
      feito = Sobreviventes::Descanso.levanta!(ana.reload, minuto: fim, mundo: mundo)
      expect(feito).to include('fechou' => false, 'interrompido' => false)
      expect(feito['frio']).to include('pede' => true, 'conta' => false)
      expect(ana.reload).to have_attributes(deitado_em: nil, exaustao: 2)
    end

    it 'no alpendre, na cama e com a fogueira acesa a noite não é fria: sem teste' do
      Sobreviventes::Inventario.adiciona!(ana, 'alpendre-de-galhos' => 1, 'cama-de-folhas' => 1)
      described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'alpendre-de-galhos', minuto: deitou)
      described_class.coloca!(ana, mapa: mapa, col: 10, lin: 5, item: 'cama-de-folhas', minuto: deitou)
      described_class.abriga!(ana.reload, mapa: mapa, col: 10, lin: 5, minuto: deitou, vila: vila)
      feito = Sobreviventes::Descanso.levanta!(ana.reload, minuto: fim, mundo: mundo)
      expect(feito['frio']).to include('pede' => false, 'conta' => true, 'teste' => nil, 'faixa' => 'amena', 'correcao' => 2)
      expect(feito).to include('fechou' => true)
    end
  end
  describe 'a fogueira salva (doc 54 S5a)' do
    def salva!(pe: { col: 6, lin: 5 }, minuto: m0 + 1)
      described_class.salva_na_fogueira!(ana, mapa: mapa, col: 5, lin: 5, minuto: minuto, agora: Time.current, pe: pe)
    end

    before do
      poe_a_fogueira!
      Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 6, 'lin' => 5 })
    end

    it 'acesa e com o pé ao lado salva; apagada, longe ou o pé longe da posição guardada recusa' do
      expect { salva! }.to raise_error(Sobreviventes::Coleta::Recusa, 'a fogueira precisa estar acesa')
      fila.push(15)
      expect(acende!(m0)).to include(acendeu: true)
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 12, 'lin' => 5 })
      expect { salva!(pe: { col: 12, lin: 5 }) }.to raise_error(Sobreviventes::Coleta::Recusa, 'chegue perto da fogueira')
      # o pé ao lado do fogo não vale se a posição guardada está longe dele (seria teletransporte): vale a posição
      expect { salva! }.to raise_error(Sobreviventes::Coleta::Recusa, 'chegue perto da fogueira')
      expect(ana.reload.fogueira_salva).to be_nil
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 9, 'lin' => 5 }) # a 3 células do pé: a folga

      salva = salva!
      expect(salva).to include('battle_map_id' => mapa.id, 'col' => 5, 'lin' => 5, 'objeto_id' => 'peca-fogueira_apagada-5-5',
                               'minuto' => m0 + 1)
      expect(ana.reload.fogueira_salva).to eq(salva)
      expect(described_class.para_api(ana, vila: vila, mundo: mundo, minuto: m0 + 1)[:fogueira_salva]).to eq(salva)
    end

    it 'em combate (um encontro de caça vivo dela) recusa' do
      fila.push(15)
      acende!(m0)
      bicho = { 'id' => 'bicho-1', 'tipo' => MapaBloco::BICHO, 'especie' => 'coelho', 'estado' => 'vivo', 'virado' => 's', 'col' => 8, 'lin' => 8, 'casa_col' => 8, 'casa_lin' => 8, 'pv' => 1,
                'encontro' => { 'id' => 'e1', 'sob' => ana.id, 'desde' => Time.current.iso8601 } }
      bloco.reload.update!(objetos: bloco.objetos + [bicho])
      expect { salva! }.to raise_error(Sobreviventes::Coleta::Recusa, 'não dá para salvar no meio de um combate')
      # a trava vencida (15 min) já não é combate
      travel_to(Time.current + 16.minutes) { expect(salva!).to include('col' => 5) }
    end

    it 'deitar para o descanso longo ao lado da fogueira acesa salva sozinho; longe, não' do
      Sobreviventes::Descanso.deita!(ana, minuto: m0)
      expect(ana.reload.fogueira_salva).to be_nil # apagada
      ana.update!(deitado_em: nil)
      fila.push(15)
      acende!(m0)
      ana.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 12, 'lin' => 5 })
      Sobreviventes::Descanso.deita!(ana.reload, minuto: m0 + 1)
      expect(ana.reload.fogueira_salva).to be_nil # longe
      ana.update!(deitado_em: nil, posicao: { 'battle_map_id' => mapa.id, 'col' => 5, 'lin' => 6 })
      Sobreviventes::Descanso.deita!(ana.reload, minuto: m0 + 2)
      expect(ana.reload.fogueira_salva).to include('col' => 5, 'lin' => 5, 'minuto' => m0 + 2)
    end
  end

  describe 'a paliçada e a tocha de poste (R4)' do
    def peca_no_bloco(nome, col, lin)
      bloco.reload.objetos.find { |o| o['peca'] == nome && o['col'] == col && o['lin'] == lin }
    end

    it 'o trecho e o portão se põem com o rumo (u por padrão); o rumo ruim recusa e o kit fica; o portão alterna' do
      Sobreviventes::Inventario.adiciona!(ana, 'trecho-de-palicada' => 2, 'portao-da-palicada' => 1)
      described_class.coloca!(ana, mapa: mapa, col: 5, lin: 5, item: 'trecho-de-palicada', minuto: m0, rumo: 'v')
      expect(peca_no_bloco('trecho_de_palicada', 5, 5)).to include('rumo' => 'v', 'colunas' => 1, 'linhas' => 1)
      described_class.coloca!(ana, mapa: mapa, col: 6, lin: 5, item: 'portao-da-palicada', minuto: m0)
      expect(peca_no_bloco('portao_da_palicada', 6, 5)).to include('rumo' => 'u', 'aberto' => false)

      expect { described_class.coloca!(ana, mapa: mapa, col: 7, lin: 5, item: 'trecho-de-palicada', minuto: m0, rumo: 'x') }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'o rumo é u ou v')
      expect(Sobreviventes::Inventario.quantidades(ana.reload)).to eq('trecho-de-palicada' => 1)

      feito = described_class.alterna_o_portao!(ana, mapa: mapa, col: 6, lin: 5)
      expect(feito).to include(aberto: true)
      expect(peca_no_bloco('portao_da_palicada', 6, 5)['aberto']).to be(true)
      expect(described_class.alterna_o_portao!(ana, mapa: mapa, col: 6, lin: 5)).to include(aberto: false)
      expect { described_class.alterna_o_portao!(ana, mapa: mapa, col: 5, lin: 5) }
        .to raise_error(Sobreviventes::Coleta::Recusa, 'não há portão nesta célula')
    end

    describe 'a tocha de poste' do
      before do
        Sobreviventes::Inventario.adiciona!(ana, 'tocha-de-poste' => 1)
        described_class.coloca!(ana, mapa: mapa, col: 10, lin: 10, item: 'tocha-de-poste', minuto: m0)
      end

      def acende_a_tocha!(minuto)
        described_class.acende_a_tocha!(ana.reload, mapa: mapa, col: 10, lin: 10, minuto: minuto, vila: vila)
      end

      it 'sem fogo perto não acende; com a fogueira acesa a até 2 células, arde 8 h e a agenda a apaga' do
        expect(peca_no_bloco('tocha_de_poste', 10, 10)).to include('acesa' => false, 'combustivel_min' => 480)
        expect { acende_a_tocha!(m0) }.to raise_error(Sobreviventes::Coleta::Recusa, 'precisa de fogo perto para acender a tocha')

        Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1, 'lasca-de-pedra' => 1)
        described_class.coloca!(ana, mapa: mapa, col: 11, lin: 11, item: 'fogueira-montada', minuto: m0)
        fila.push(20)
        expect(acende!(m0, col: 11, lin: 11)[:acendeu]).to be(true)

        acende_a_tocha!(m0)
        expect(peca_no_bloco('tocha_de_poste', 10, 10)).to include('acesa' => true, 'apaga_em' => m0 + 480)
        expect { acende_a_tocha!(m0 + 1) }.to raise_error(Sobreviventes::Coleta::Recusa, 'a tocha já está acesa')
        fim = mundo.eventos.find_by(tipo: 'tocha_de_poste_apaga')
        expect(fim).to have_attributes(minuto: m0 + 480)

        # a luz da tocha vale para a matilha enquanto arde (a fogueira ao lado também; aqui só a tocha, longe dela)
        luz = Sobreviventes::Matilha.luz_do_mapa(mapa, vila, m0 + 10)
        expect(luz.call(13, 10)).to be(true)

        corre!(m0 + 480)
        expect(peca_no_bloco('tocha_de_poste', 10, 10)).to include('acesa' => false, 'combustivel_min' => 0)
        expect(fim.reload.resultado).to include('fim' => 'apagou')
        expect { acende_a_tocha!(m0 + 481) }.to raise_error(Sobreviventes::Coleta::Recusa, 'a tocha já queimou até o fim')
      end

      it 'a chuva forte não deixa acender' do
        vila.update!(clima: { 'chuva' => 'forte', 'desde' => m0, 'ate' => m0 + 600 })
        expect { acende_a_tocha!(m0) }.to raise_error(Sobreviventes::Coleta::Recusa, 'a chuva forte apaga a tocha')
      end
    end
  end
end
