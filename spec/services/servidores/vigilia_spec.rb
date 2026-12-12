# frozen_string_literal: true

require 'rails_helper'

# A vigília da vila da coluna (R8): a escala do guarda pelo minuto de jogo (os MESMOS casos do front), os postos do portão e da
# torre e o rodízio do guarda único.
RSpec.describe Servidores::Vigilia do
  let(:casos) { JSON.parse(Rails.root.join('config/mundo/vigilia_casos.json').read) }

  it 'os turnos de 2 h das 20h às 4h batem com os casos compartilhados' do
    casos['turnos'].each do |c|
      expect(described_class.turno(c['minuto_do_dia'])).to eq(c['turno']), "minuto #{c['minuto_do_dia']}"
    end
  end

  it 'a escala bate com os casos compartilhados com o front (postos fora de ordem, portões primeiro)' do
    casos['escalas'].each do |c|
      e = c['entrada']
      postos = e['so_os_portoes'] ? casos['postos'].select { |p| p['tipo'] == 'portao' } : casos['postos']
      feito = described_class.escala(e['moradores'], postos, e['minuto_do_dia'], e['dia'])
      esperado = c['esperado']
      expect(feito[:turno]).to eq(esperado['turno']), c['nome']
      expect(feito[:noite]).to eq(esperado['noite']), c['nome']
      expect(feito[:guardas].map { |g| [g[:posto], g[:morador]] }).to eq(esperado['guardas'].map { |g| [g['posto'], g['morador']] }), c['nome']
    end
  end

  it 'o guarda único alterna o portão e a torre de turno em turno (o rodízio do servidor)' do
    postos = [{ 'id' => 'torre@1,1', 'tipo' => 'torre' }, { 'id' => 'portao@2,2', 'tipo' => 'portao' }]
    noite = [1200, 1320, 0, 120].map { |m| described_class.escala(['guarda'], postos, m, 5, rodizio: true)[:guardas].first[:posto] }
    expect(noite.uniq.sort).to eq(%w[portao@2,2 torre@1,1])
    expect(noite.each_cons(2).map { |a, b| a != b }).to all(be(true))
    # a mesma entrada, a mesma saída
    expect(described_class.escala(['guarda'], postos, 1320, 5, rodizio: true)).to eq(described_class.escala(['guarda'], postos, 1320, 5, rodizio: true))
  end

  describe 'a guarnição da vila' do
    let(:mapa) do
      dono = create(:user)
      servidor, = Servidores::Cria.call(user: dono, semente: 7)
      servidor.mapa_em_blocos
    end
    let(:vila) do
      { 'col' => 100, 'lin' => 100, 'casas' => [], 'marcos' => [],
        'moradores' => [{ 'id' => 'guarda', 'nome' => 'Dara', 'oficio' => 'guarda', 'estado' => 'morando', 'casa' => nil }] }
    end

    def peca!(nome, col, lin, **extra)
      bc = col.div(MapaBloco::LADO)
      bl = lin.div(MapaBloco::LADO)
      mapa.garante_blocos!([[bc, bl]])
      bloco = mapa.mapa_blocos.find_by!(bc: bc, bl: bl)
      # sem a validação: a peça `torre_da_palicada` é do R7 e pode ainda não estar no vocabulário
      bloco.update_columns(objetos: bloco.objetos + [{ 'id' => "peca-#{nome}-#{col}-#{lin}", 'tipo' => MapaBloco::PECA, 'peca' => nome,
                                                'col' => col, 'lin' => lin, 'colunas' => 1, 'linhas' => 1 }.merge(extra.stringify_keys)])
    end

    before { mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila)) }

    it 'o portão ganha o posto 1 passo para dentro e a torre o do meio; só o guarda `morando` vigia' do
      peca!('portao_da_palicada', 100, 112)
      peca!('torre_da_palicada', 90, 90, colunas: 2, linhas: 2)
      postos = described_class.postos(mapa)
      expect(postos.map { |p| [p['id'], p['col'], p['lin']] }).to eq([['portao@100,112', 100, 111], ['torre@90,90', 90, 90]])

      noite = described_class.guarnicao(mapa, 3 * 1440 + 1260)
      expect(noite).to include(turno: 0, em_servico: true)
      expect(noite[:guardas].size).to eq(1)
      dia = described_class.guarnicao(mapa, (3 * 1440) + 600)
      expect(dia).to include(turno: nil, em_servico: false, guardas: [], torres_guarnecidas: [])

      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => [vila['moradores'][0].merge('estado' => 'a_caminho')])))
      expect(described_class.guarnicao(mapa, 3 * 1440 + 1260)[:guardas]).to eq([])
    end

    it 'a torre só conta quando há alguém no posto (o guarda único passa pela torre num dos turnos da noite)' do
      peca!('portao_da_palicada', 100, 112)
      peca!('torre_da_palicada', 90, 90)
      guarnecida = [1200, 1320, 0, 120].map { |m| described_class.torre_guarnecida?(mapa, (3 * 1440) + m) }
      expect(guarnecida).to include(true, false)
    end
  end
end
