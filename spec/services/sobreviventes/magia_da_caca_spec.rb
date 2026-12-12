# frozen_string_literal: true

require 'rails_helper'

# As magias da caça do Patrulheiro (doc 52 C5): o espaço gasto só depois das validações, o estado no `tutorial['magias']`, a
# concentração entre a Marca e os Passos e a Amizade Animal (o bicho rola SAB contra a CD; manso não foge e ferir acaba a amizade).
RSpec.describe Sobreviventes::MagiaDaCaca do
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila) }
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  let(:sheet)  { create(:sheet, current_level: 9, wis: 17) }
  let(:minuto) { 600 }
  let(:ficha)  do
    { 'nivel' => 9, 'mod_sab' => 3, 'proficiencia' => 4, 'sobrevivencia' => true, 'percepcao' => false, 'terrenos' => [], 'zonas' => [],
      'bestas' => true, 'magias' => %w[marca passos amizade falar localizar], 'cd_magia' => 15 }
  end
  let(:cervo)  { Sobreviventes::CacaNoMundo.novo_bicho('cervo', 8, 5).merge('id' => 'bicho-cervo-1') }
  let(:coelho) { Sobreviventes::CacaNoMundo.novo_bicho('coelho', 9, 5).merge('id' => 'bicho-coelho-1') }
  let(:longe)  { Sobreviventes::CacaNoMundo.novo_bicho('cervo', 30, 30).merge('id' => 'bicho-cervo-2') }

  before do
    create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, objetos: [cervo, coelho, longe])
    # o teto de espaços é do servidor: um Patrulheiro de nível 9 (4/3/2)
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 4, '2' => 3, '3' => 2))
  end

  def conjura(magia, circulo: 1, alvo: nil, especie: nil, lido: ficha, em: minuto, alvos: nil)
    described_class.conjura!(ana, ficha_lida: lido, sheet: sheet, magia: magia, circulo: circulo, col: 5, lin: 5, alvo: alvo,
                                  especie: especie, mapa: mapa, minuto: em, mundo: mundo, alvos: alvos)
  end

  # o livro da caça do sobrevivente (a caça não escreve no runtime da ficha da mesa)
  def gastos
    described_class.gastos(ana.reload)
  end

  describe 'a Marca do Caçador' do
    it 'valida o alvo, gasta o espaço do círculo no livro da caça (não na ficha) e grava o estado' do
      feito = conjura('marca', alvo: 'bicho-cervo-1')
      expect(feito[:conjura]).to eq(magia: 'marca', alvo: 'bicho-cervo-1', especie: 'cervo', ate_min: minuto + 60)
      expect(feito).not_to include(:runtime)
      expect(gastos).to eq('1' => 1)
      expect(sheet.reload.runtime!.spell_slots_used).to eq({})
      expect(ana.reload.tutorial['magias']).to include('marca' => { 'alvo' => 'bicho-cervo-1', 'especie' => 'cervo', 'mapa_id' => mapa.id,
                                                                    'ate_min' => minuto + 60 })
      expect(described_class.marca_ativa(ana, minuto + 59)).to be_present
      expect(described_class.marca_ativa(ana, minuto + 60)).to be_nil
    end

    it 'com o espaço de 3º dura 8 h; recusa o círculo menor, o longe, o desconhecido e a magia não conhecida, sem gastar' do
      expect(conjura('marca', circulo: 3, alvo: 'bicho-cervo-1')[:conjura][:ate_min]).to eq(minuto + 480)
      usado = gastos
      expect { conjura('marca', circulo: 6, alvo: 'bicho-cervo-1') }.to raise_error(Sobreviventes::Caca::Recusa, /circulo/)
      expect { conjura('passos', circulo: 1) }.to raise_error(Sobreviventes::Caca::Recusa, /circulo/)
      expect { conjura('marca', alvo: 'bicho-cervo-2') }.to raise_error(Sobreviventes::Caca::Recusa, 'longe demais')
      expect { conjura('marca', alvo: 'nada') }.to raise_error(Sobreviventes::Caca::Recusa, 'o bicho não está aqui')
      expect { conjura('marca', alvo: 'bicho-cervo-1', lido: ficha.merge('magias' => [])) }
        .to raise_error(Sobreviventes::Caca::Recusa, 'você não conhece essa magia')
      expect(gastos).to eq(usado)
    end

    it 'o teto de espaços é do servidor: sem o círculo na ficha ou com todos gastos, recusa sem gastar' do
      expect { conjura('marca', circulo: 4, alvo: 'bicho-cervo-1') }.to raise_error(Sobreviventes::Caca::Recusa, /você não tem espaço de 4º/)
      2.times { |i| conjura('marca', circulo: 3, alvo: 'bicho-cervo-1', em: minuto + i) }
      expect { conjura('marca', circulo: 3, alvo: 'bicho-cervo-1', em: minuto + 9) }.to raise_error(Sobreviventes::Caca::Recusa, /sem espaço de 3º/)
      expect(gastos).to eq('3' => 2)
    end

    it 'é concentração: os Passos encerram a Marca' do
      conjura('marca', alvo: 'bicho-cervo-1')
      feito = conjura('passos', circulo: 2, em: minuto + 5)
      expect(feito[:conjura]).to eq(magia: 'passos', furtividade: 10, sem_rastro: true, ate_min: minuto + 65)
      magias = ana.reload.tutorial['magias']
      expect(magias).not_to have_key('marca')
      expect(magias['concentracao']).to eq('magia' => 'passos', 'ate_min' => minuto + 65)
    end
  end

  describe 'a Amizade Animal' do
    it 'na falha do bicho ele fica manso (não foge, ferir acaba a amizade); no sucesso dele só gasta o espaço' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      feito = conjura('amizade', alvo: 'bicho-coelho-1')[:conjura]
      expect(feito).to include(magia: 'amizade', alvo: 'bicho-coelho-1', manso: true, ate_min: minuto + 1440, cd: 15)
      expect(described_class.manso?(ana.reload, 'bicho-coelho-1', minuto + 10)).to be(true)
      described_class.apaga_a_amizade!(ana, 'bicho-coelho-1')
      expect(described_class.manso?(ana.reload, 'bicho-coelho-1', minuto + 10)).to be(false)

      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(20)
      outro = conjura('amizade', alvo: 'bicho-coelho-1', em: minuto + 30)[:conjura]
      expect(outro).to include(manso: false, ate_min: nil)
      expect(gastos).to eq('1' => 2)
    end

    it 'repetir no mesmo bicho e no mesmo minuto recusa ANTES de gastar o espaço' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(20)
      conjura('amizade', alvo: 'bicho-coelho-1')
      expect { conjura('amizade', alvo: 'bicho-coelho-1') }.to raise_error(Sobreviventes::Caca::Recusa, 'o bicho ainda resiste: espere um pouco')
      expect(gastos).to eq('1' => 1)
    end

    it 'o manso não foge do espantar' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      conjura('amizade', alvo: 'bicho-coelho-1')
      feito = Sobreviventes::CacaNoMundo.espanta!(ana.reload, mapa: mapa, bc: 0, bl: 0, objeto_id: 'bicho-coelho-1', col: 9, lin: 6,
                                                              minuto: minuto + 1)
      expect([feito[:bicho]['col'], feito[:bicho]['lin']]).to eq([9, 5])
    end
  end

  describe 'a amizade no grupo' do
    it 'ferir o manso acaba a amizade em TODOS os sobreviventes da vila, e o manso de um membro vale para o outro' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      conjura('amizade', alvo: 'bicho-coelho-1')
      bia = create(:sobrevivente, vila: vila)
      expect(described_class.manso_no_grupo?(bia, 'bicho-coelho-1', minuto + 10)).to be(true)
      described_class.apaga_a_amizade!(bia, 'bicho-coelho-1')
      expect(described_class.manso?(ana.reload, 'bicho-coelho-1', minuto + 10)).to be(false)
      expect(described_class.manso_no_grupo?(bia, 'bicho-coelho-1', minuto + 10)).to be(false)
    end
  end

  describe 'Localizar e Falar com Animais' do
    it 'o Localizar dá a direção e a distância do mais perto da espécie, e achou false se não há' do
      feito = conjura('localizar', circulo: 2, especie: 'cervo')[:conjura]
      expect(feito).to eq(magia: 'localizar', especie: 'cervo', achou: true, direcao: 'e', distancia_cel: 3)
      expect(conjura('localizar', circulo: 2, especie: 'lobo')[:conjura]).to eq(magia: 'localizar', especie: 'lobo', achou: false,
                                                                               direcao: nil, distancia_cel: nil)
    end

    it 'o Falar conta o que a besta viu por perto (por espécie, do mais perto ao mais longe), menos ela' do
      feito = conjura('falar', alvo: 'bicho-cervo-1')[:conjura]
      expect(feito).to include(magia: 'falar', alvo: 'bicho-cervo-1')
      expect(feito[:outros].first).to eq(especie: 'coelho', quantos: 1, direcao: 'e', distancia_cel: 4)
      expect(feito[:outros].map { |o| o[:especie] }).not_to include('bicho-cervo-1')
    end
  end

  describe 'o espaço no sobrevivente e o descanso longo do jogo' do
    it 'conta os gastos no sobrevivente (o runtime da ficha zerado não devolve) e o descanso que fecha zera e solta a ficha' do
      allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 1))
      conjura('marca', alvo: 'bicho-cervo-1')
      expect(ana.reload.tutorial['magias']['gastos']).to eq('1' => 1)
      sheet.runtime!.update!(spell_slots_used: {})
      expect { conjura('marca', alvo: 'bicho-cervo-1') }.to raise_error(Sobreviventes::Caca::Recusa, /sem espaço de 1º/)
      ana.update!(tutorial: ana.tutorial.merge('ficha_da_caca' => sheet.id), deitado_em: 0)
      Sobreviventes::Descanso.levanta!(ana, minuto: 600, mundo: mundo)
      expect(ana.reload.tutorial).not_to include('ficha_da_caca')
      expect(ana.tutorial['magias']).not_to include('gastos')
      expect(conjura('marca', alvo: 'bicho-cervo-1')[:conjura][:alvo]).to eq('bicho-cervo-1')
    end

    it 'a concentração não passa a noite nem a queda: o descanso e o cair a 0 PV apagam a Marca e os Passos; a amizade fica' do
      conjura('marca', alvo: 'bicho-cervo-1')
      ana.update!(tutorial: ana.reload.tutorial.deep_merge('magias' => { 'amizade' => { 'bicho-coelho-1' => minuto + 60 } }))
      described_class.recarga_do_descanso!(ana)
      expect(ana.reload.tutorial['magias'].keys).to contain_exactly('amizade')
      conjura('passos', circulo: 2)
      Sobreviventes::Saude.cai!(ana, minuto: minuto, mundo: mundo)
      expect(ana.reload.tutorial['magias']).not_to include('passos', 'concentracao')
      expect(ana.tutorial['magias']).to include('amizade', 'gastos')
    end
  end

  describe 'C6.1: as regras do livro que faltavam' do
    it 'o dano com a concentração de pé pede TR de CON (CD 10 ou metade do dano): passou, fica; falhou, a Marca cai' do
      ana.update!(pv: 40, pv_max: 40)
      conjura('marca', alvo: 'bicho-cervo-1')
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(20)
      conta = Sobreviventes::Saude.sofre_dano!(ana.reload, dano: 30, minuto: minuto + 1, mundo: mundo)
      expect(conta['concentracao']).to include('manteve' => true, 'cd' => 15)
      expect(described_class.marca_ativa(ana.reload, minuto + 2)).to be_present

      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      conta = Sobreviventes::Saude.sofre_dano!(ana.reload, dano: 2, minuto: minuto + 3, mundo: mundo)
      expect(conta['concentracao']).to include('manteve' => false, 'cd' => 10)
      expect(ana.reload.tutorial['magias']).not_to include('marca', 'concentracao')
      expect(Sobreviventes::Saude.sofre_dano!(ana, dano: 2, minuto: minuto + 4, mundo: mundo)).not_to include('concentracao')
    end

    it 'a Amizade pega +1 bicho por círculo acima do 1º: no 2º, dois bichos, cada um com o seu dado; no 1º, recusa o segundo sem gastar' do
      expect { conjura('amizade', alvo: 'bicho-coelho-1', alvos: ['bicho-cervo-1']) }
        .to raise_error(Sobreviventes::Caca::Recusa, 'no 1º círculo a Amizade pega até 1 bicho')
      expect(gastos).to eq({})
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      feito = conjura('amizade', circulo: 2, alvo: 'bicho-coelho-1', alvos: ['bicho-cervo-1'])[:conjura]
      expect(feito).to include(magia: 'amizade', alvo: 'bicho-coelho-1', manso: true)
      expect(feito[:alvos].map { |r| [r[:alvo], r[:manso]] }).to eq([['bicho-coelho-1', true], ['bicho-cervo-1', true]])
      expect(feito[:alvos].map { |r| r[:rolagem_id] }.uniq.size).to eq(2)
      expect(%w[bicho-coelho-1 bicho-cervo-1].map { |id| described_class.manso?(ana.reload, id, minuto + 1) }).to eq([true, true])
      expect(gastos).to eq('2' => 1)
      # (a revisão da C6.1) o bicho já manso do grupo não rola de novo nem gasta; a recusa diz qual
      expect { conjura('amizade', alvo: 'bicho-cervo-1') }.to raise_error(Sobreviventes::Caca::Recusa, 'o cervo já está manso')
      expect(gastos).to eq('2' => 1)
    end

    it 'os Passos valem para o aliado a até 6 células de quem conjurou, no mesmo mapa e enquanto duram' do
      bia = create(:sobrevivente, vila: vila)
      bia.update!(posicao: { 'battle_map_id' => mapa.id, 'col' => 10, 'lin' => 10 },
                  tutorial: { 'magias' => { 'passos' => { 'ate_min' => minuto + 60 } } })
      expect(described_class.passos_valem?(ana, minuto, mapa_id: mapa.id, col: 16, lin: 10)).to be(true)
      expect(described_class.passos_valem?(ana, minuto, mapa_id: mapa.id, col: 17, lin: 10)).to be(false)
      expect(described_class.passos_valem?(ana, minuto, mapa_id: mapa.id + 1, col: 10, lin: 10)).to be(false)
      expect(described_class.passos_valem?(ana, minuto + 60, mapa_id: mapa.id, col: 10, lin: 10)).to be(false)
    end

    it 'a Marca é de quem conjurou: no mesmo bicho, o colega não ganha a vantagem; e a magia que vence no minuto do teste já não vale' do
      bia = create(:sobrevivente, vila: vila)
      conjura('marca', alvo: 'bicho-cervo-1')
      expect(described_class.marca_ativa(bia, minuto + 1)).to be_nil
      expect(described_class.marca_ativa(ana.reload, minuto + 59)).to be_present
      expect(described_class.marca_ativa(ana, minuto + 60)).to be_nil
    end
  end

  describe 'C6.2d: a concentração do combate no livro' do
    it 'concentra! grava qualquer magia de 10 min ou mais e derruba a anterior; a de rodadas é recusada; encerra! solta' do
      conjura('marca', alvo: 'bicho-cervo-1')
      feita = described_class.concentra!(ana.reload, magia: 'pele-de-arvore', ate_min: minuto + 60, minuto: minuto + 1)
      expect(feita).to eq('magia' => 'pele-de-arvore', 'ate_min' => minuto + 60)
      expect(ana.reload.tutorial['magias']).not_to include('marca')
      expect(described_class.ativas(ana, minuto + 2)['concentracao']).to include('magia' => 'pele-de-arvore')
      expect { described_class.concentra!(ana, magia: 'escudo-da-fe', ate_min: minuto + 5, minuto: minuto) }
        .to raise_error(Sobreviventes::Caca::Recusa, /10 min/)
      described_class.concentra!(ana, magia: 'passos', ate_min: minuto + 60, minuto: minuto + 1)
      expect(ana.reload.tutorial['magias']).to include('passos' => { 'ate_min' => minuto + 60 })
      expect(described_class.encerra!(ana)).to be(true)
      expect(ana.reload.tutorial['magias']).not_to include('concentracao', 'passos')
      expect(described_class.encerra!(ana)).to be(false)
    end

    it 'concentra! aceita o relógio fracionário (piso), tolera 1 min na fronteira, recusa prazo acima do teto e não herda o território do alvo antigo' do
      feita = described_class.concentra!(ana, magia: 'pele-de-arvore', ate_min: minuto + 30.7, minuto: minuto)
      expect(feita['ate_min']).to eq(minuto + 30)
      expect { described_class.concentra!(ana, magia: 'pele-de-arvore', ate_min: minuto + 9, minuto: minuto) }.not_to raise_error
      expect { described_class.concentra!(ana, magia: 'pele-de-arvore', ate_min: minuto + 1441, minuto: minuto) }.to raise_error(Sobreviventes::Caca::Recusa, /prazo/)
      expect { described_class.concentra!(ana, magia: 'passos', ate_min: minuto + 1440, minuto: minuto) }.to raise_error(Sobreviventes::Caca::Recusa, /prazo/)
      ana.update!(tutorial: (ana.tutorial || {}).merge('magias' => { 'marca' => { 'alvo' => 'a', 'especie' => 'cervo', 'territorio' => 't', 'mapa_id' => 9, 'ate_min' => minuto + 60 },
                                                                      'concentracao' => { 'magia' => 'marca', 'ate_min' => minuto + 60 } }))
      described_class.concentra!(ana.reload, magia: 'marca', ate_min: minuto + 60, minuto: minuto, alvo: 'b')
      expect(ana.reload.tutorial['magias']['marca']).to eq('alvo' => 'b', 'ate_min' => minuto + 60)
    end

    it 'o desfecho da luta não testa a concentração de novo (testa_concentracao: false), mas a concentração qualquer sofre o TR de CON' do
      ana.update!(pv: 40, pv_max: 40)
      described_class.concentra!(ana, magia: 'pele-de-arvore', ate_min: minuto + 60, minuto: minuto)
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
      conta = Sobreviventes::Saude.sofre_dano!(ana.reload, dano: 4, minuto: minuto + 1, mundo: mundo, testa_concentracao: false)
      expect(conta).not_to include('concentracao')
      expect(ana.reload.tutorial['magias']).to include('concentracao')
      conta = Sobreviventes::Saude.sofre_dano!(ana, dano: 4, minuto: minuto + 2, mundo: mundo)
      expect(conta['concentracao']).to include('manteve' => false)
      expect(ana.reload.tutorial['magias']).not_to include('concentracao')
    end
  end
end
