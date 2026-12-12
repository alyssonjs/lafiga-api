# frozen_string_literal: true

require 'rails_helper'

# O rastro da caça no mundo (doc 52 C2): o teste de Sobrevivência que acha as pegadas, a espera da falha, o rastreador que não
# vigia e o faro na chuva. O d20 sai fixo pelo stub da fonte HMAC (Dados::Fonte::Hmac#d).
RSpec.describe Sobreviventes::RastroNoMundo do
  let(:group)  { create(:group) }
  let(:mundo)  { create(:mundo, group: group) }
  let(:vila)   { create(:vila, group: group) }
  let(:ana)    { create(:sobrevivente, vila: vila) } # SAB 13 (+1), Sobrevivência (+2)
  let(:mapa)   { create(:battle_map, :vila, group: group) }
  # um rato (noturno) do território (1, 1); o abrigo dele é a célula onde toda trilha começa e acaba
  let(:abrigo) { Sobreviventes::PopulacaoDaFauna.candidato('rato', 1, 1, mapa.semente.to_i) }
  let(:minuto) { (5 * 1440) + (23 * 60) }
  let(:rato) do
    Sobreviventes::CacaNoMundo.novo_bicho('rato', abrigo[0], abrigo[1])
                              .merge('id' => 'bicho-rato-t1-1-0', 'territorio' => [1, 1], 'indice' => 0)
  end

  before do
    create(:mapa_bloco, battle_map: mapa, bc: abrigo[0].div(40), bl: abrigo[1].div(40), objetos: [rato])
  end

  def rastreia(col: abrigo[0], lin: abrigo[1], em: minuto, luz: true)
    described_class.rastreia!(ana, mapa: mapa, col: col, lin: lin, minuto: em, mundo: mundo, luz: luz)
  end

  def fixa_o_d20(valor)
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(valor)
  end

  describe '.rastreia!' do
    it 'com o 20 acha as pegadas (a CD do chão, a idade) e devolve o formato do contrato' do
      fixa_o_d20(20)
      feito = rastreia[:rastro]
      expect(feito).to include(total: 23, natural: 20, minuto: minuto)
      expect(feito[:rolagem_id]).to be_a(Integer)
      expect(feito[:pegadas]).not_to be_empty
      expect(feito[:pegadas].first).to include(:col, :lin, :especie, :idade_min, :dc, :dl, :cd)
      expect(feito[:pegadas].map { |p| p[:especie] }.uniq).to eq(['rato'])
      # grama (15) com luz, mais 5 por dia de idade: a mais fresca custa 15 e a CD nunca desce com a idade
      expect(feito[:pegadas].first[:cd]).to eq(15)
      expect(feito[:pegadas].map { |p| p[:cd] }).to eq(feito[:pegadas].map { |p| p[:cd] }.sort)
      expect(feito[:pegadas].map { |p| p[:idade_min] }).to eq(feito[:pegadas].map { |p| p[:idade_min] }.sort)
    end

    it 'com o 1 não acha nada e a falha guardada bloqueia o 2º teste perto, antes de 10 min' do
      fixa_o_d20(1)
      expect(rastreia[:rastro][:pegadas]).to eq([])
      expect { rastreia(col: abrigo[0] + 2, em: minuto + 3) }
        .to raise_error(Sobreviventes::Caca::Recusa, /procure noutro lugar ou espere 7 min/)
      # longe da falha (6 células ou mais) ou passada a espera: pode
      expect { rastreia(col: abrigo[0] + 6, em: minuto + 3) }.not_to raise_error
      expect { rastreia(em: minuto + 10) }.not_to raise_error
    end

    it 'o sangue do bicho ferido aparece a todos, mesmo na falha, com 5 a menos na CD' do
      fixa_o_d20(1)
      ferido = rato.merge('pv' => 0, 'sangue' => [{ 'col' => abrigo[0] + 1, 'lin' => abrigo[1], 'minuto' => minuto - 10 }])
      mapa.mapa_blocos.find_by!(bc: abrigo[0].div(40), bl: abrigo[1].div(40)).update!(objetos: [ferido.merge('estado' => 'abatido')])
      pegadas = rastreia[:rastro][:pegadas]
      expect(pegadas.size).to eq(1)
      expect(pegadas.first).to include(sangue: true, especie: 'rato', col: abrigo[0] + 1, idade_min: 10, cd: 10)
    end

    it 'a noite sem luz sobe a CD em 5 (de 15 para 20)' do
      fixa_o_d20(20)
      expect(rastreia(luz: false)[:rastro][:pegadas].first[:cd]).to eq(20)
    end

    it 'quem rastreia não vigia até acabar o teste' do
      fixa_o_d20(20)
      expect(described_class.vigia?(ana, minuto)).to be(true)
      rastreia
      expect(described_class.vigia?(ana.reload, minuto)).to be(false)
      expect(described_class.vigia?(ana, minuto + 1)).to be(true)
    end
  end

  describe '.fareja!' do
    def fareja(em: minuto)
      described_class.fareja!(ana, mapa: mapa, col: abrigo[0] - 3, lin: abrigo[1], minuto: em, mundo: mundo)
    end

    it 'na chuva não acha e não rola' do
      ana.vila.update!(clima: { 'chuva' => 'fraca', 'desde' => minuto - 10, 'ate' => minuto + 60 })
      expect { expect(fareja).to eq(faro: { achou: false, motivo: 'chuva' }) }.not_to change(Dados::Rolagem, :count)
    end

    it 'sem bicho à vista não rola; com o 20 acha a espécie, a direção e a distância' do
      expect { expect(fareja(em: minuto)[:faro]).to include(:achou) }.to change(Dados::Rolagem, :count).by(1)
      fixa_o_d20(20)
      expect(fareja(em: minuto + 1)[:faro]).to include(achou: true, especie: 'rato', direcao: 'e', distancia: 'perto', cd: 12 + 3)
    end
  end

  describe '.fareja! com a Marca' do
    it 'vai no bicho marcado (dentro do raio) e não no mais perto' do
      outro = Sobreviventes::CacaNoMundo.novo_bicho('rato', abrigo[0], abrigo[1] - 4).merge('id' => 'bicho-rato-marcado')
      mapa.mapa_blocos.find_by!(bc: abrigo[0].div(40), bl: abrigo[1].div(40)).update!(objetos: [rato, outro])
      fixa_o_d20(20)
      sem = described_class.fareja!(ana, mapa: mapa, col: abrigo[0] - 3, lin: abrigo[1], minuto: minuto, mundo: mundo)
      expect(sem[:faro]).to include(achou: true, direcao: 'e') # o mais perto é o rato do abrigo (3 células a leste)
      ana.update!(tutorial: { 'magias' => { 'marca' => { 'alvo' => outro['id'], 'especie' => 'rato', 'ate_min' => minuto + 60 } } })
      com = described_class.fareja!(ana, mapa: mapa, col: abrigo[0] - 3, lin: abrigo[1], minuto: minuto + 1, mundo: mundo)
      expect(com[:faro]).to include(achou: true, direcao: described_class.direcao(3, -4)) # o marcado está 3 a leste e 4 ao norte
    end
  end

  # (doc 52 C5) quem rola é a FICHA do Patrulheiro (nível 9: PB 4, SAB +3, Sobrevivência), com o hash do `Patrulheiro.le`
  describe 'com a ficha do Patrulheiro' do
    let(:ficha) do
      { 'nivel' => 9, 'mod_sab' => 3, 'proficiencia' => 4, 'sobrevivencia' => true, 'percepcao' => false, 'terrenos' => ['floresta'],
        'zonas' => %w[mata mataFechada], 'bestas' => true, 'magias' => %w[marca], 'cd_magia' => 15 }
    end

    def rastreia_com(ficha, em: minuto)
      described_class.rastreia!(ana, mapa: mapa, col: abrigo[0], lin: abrigo[1], minuto: em, mundo: mundo, luz: true, ficha: ficha)[:rastro]
    end

    it 'no terreno favorito dobra o PB, as bestas dão vantagem, lê o rastro e o herói fica alerta' do
      fixa_o_d20(10)
      allow(described_class).to receive(:zona_da_celula).and_return('mata')
      feito = rastreia_com(ficha)
      # 10 + SAB 3 + PB 4 dobrado (8): os números da ficha, não os do sobrevivente (SAB +1, PB 2)
      expect(feito).to include(total: 21, vantagem_de: 'inimigo_favorito')
      expect(feito[:pegadas]).not_to be_empty
      expect(feito[:pegadas].first.keys).not_to include(:territorio)
      expect(feito[:leitura]).to match([{ especie: 'rato', quantos: a_kind_of(Integer), tamanho: 'miudo',
                                          idade_min: feito[:pegadas].map { |p| p[:idade_min] }.min }])
      expect(feito[:leitura].first[:quantos]).to be >= 1
      expect(described_class.vigia?(ana.reload, minuto)).to be(true)
      expect(Dados::Rolagem.last.detalhe).to include('especialista' => true, 'vantagem' => 'vantagem')
      expect(Dados::Rolagem.last.contexto).to include('vantagem_de' => 'inimigo_favorito')
    end

    it 'fora do terreno favorito o PB é simples, não há leitura e quem rastreia não vigia' do
      fixa_o_d20(10)
      allow(described_class).to receive(:zona_da_celula).and_return('serra')
      feito = rastreia_com(ficha)
      expect(feito).to include(total: 17)
      expect(feito).not_to have_key(:leitura)
      expect(described_class.vigia?(ana.reload, minuto)).to be(false)
    end

    it 'sem as bestas a Marca dá vantagem só no bicho marcado (nas outras vale o 1º dos dois d20)' do
      # o par sai (5, 20): com vantagem 20 + 7 = 27; sem ela 5 + 7 = 12 (< CD 15 do rato)
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(5, 20)
      allow(described_class).to receive(:zona_da_celula).and_return('serra')
      sem_bestas = ficha.merge('bestas' => false)
      ana.update!(tutorial: { 'magias' => { 'marca' => { 'alvo' => 'x', 'especie' => 'cervo', 'territorio' => [1, 1], 'ate_min' => minuto + 60 } } })
      feito = rastreia_com(sem_bestas)
      expect(feito).to include(total: 27, vantagem_de: 'marca')
      expect(feito[:pegadas]).to eq([])

      # a mesma espécie noutro território NÃO ganha a vantagem; o território do marcado, sim
      ana.update!(tutorial: { 'magias' => { 'marca' => { 'alvo' => 'x', 'especie' => 'rato', 'territorio' => [9, 9], 'ate_min' => minuto + 60 } } })
      expect(rastreia_com(sem_bestas, em: minuto + 20)[:pegadas]).to eq([])
      ana.update!(tutorial: { 'magias' => { 'marca' => { 'alvo' => 'x', 'especie' => 'rato', 'territorio' => [1, 1], 'ate_min' => minuto + 60 } } })
      expect(rastreia_com(sem_bestas, em: minuto + 40)[:pegadas]).not_to be_empty
    end

    it 'mandar ou não a ficha no mesmo minuto e célula dá o mesmo d20 (a chave não leva a ficha)' do
      allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_call_original
      allow(described_class).to receive(:zona_da_celula).and_return('serra')
      sem = rastreia[:rastro]
      ana.update!(tutorial: {}) # limpa a espera da falha: só a chave do dado interessa
      com = rastreia_com(ficha)
      expect(com[:natural]).to eq(sem[:natural])
      expect(Dados::Rolagem.where("chave LIKE 'rastreia:%'").count).to eq(1)
    end

    it 'sem a ficha segue como na C2: sem vantagem_de, sem leitura' do
      fixa_o_d20(20)
      expect(rastreia[:rastro].keys).not_to include(:vantagem_de, :leitura)
    end
  end
end
