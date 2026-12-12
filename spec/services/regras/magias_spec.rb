# frozen_string_literal: true

require 'rails_helper'

# doc 56: o núcleo das regras de magia (o TS do jogo empacotado) rodando no mini_racer
RSpec.describe Regras::Magias do
  let(:mago) do
    { 'id' => 'mago', 'pv' => 30, 'pvMax' => 30, 'ca' => 12, 'mods' => { 'int' => 3, 'des' => 2, 'con' => 1 }, 'prof' => 3,
      'atributoDeConjuracao' => 'int', 'posicao' => { 'x' => 0, 'y' => 0 } }
  end
  let(:ogro) do
    { 'id' => 'o1', 'pv' => 40, 'pvMax' => 40, 'ca' => 11, 'mods' => { 'des' => -1, 'con' => 3 }, 'prof' => 2, 'posicao' => { 'x' => 20, 'y' => 0 } }
  end
  let(:dados) { { 'semente' => 20_261_212, 'inicio' => 0 } }

  it 'o pacote existe, tem o cabeçalho com o sha256 das fontes e expõe as 5 magias de prova e os lotes A e B (doc 56 §11)' do
    expect(File.exist?(described_class::CAMINHO)).to be(true)
    expect(described_class.fonte).to match(/\A[0-9a-f]{64}\z/)
    expect(described_class.versao).to eq(1)
    expect(described_class.magias.first(5)).to eq(%w[bless fireball hex shield moonbeam])
    expect(described_class.magias).to include('bane', 'shield-of-faith', 'mage-armor', 'barkskin', 'blur', 'resistance', 'blade-ward',
                                              'stoneskin', 'magic-missile', 'inflict-wounds', 'shatter', 'arms-of-hadar', 'cure-wounds',
                                              'healing-word', 'prayer-of-healing', 'mass-healing-word', 'mass-cure-wounds')
    # os lotes C a H (as fases 1 a 4 do estudo): uma de cada
    expect(described_class.magias).to include('false-life', 'aid', 'lesser-restoration', 'hold-person', 'counterspell',
                                              'polymorph', 'wall-of-fire', 'spirit-guardians')
  end

  it 'os lotes A e B conjuram pela semente: os Mísseis em 3 dardos, a cura até o PV máximo, o Escudo da Fé no status' do
    misseis = described_class.conjura('magia' => 'magic-missile', 'circulo' => 1, 'conjurador' => mago, 'alvos' => [ogro], 'dados' => dados)
    expect(misseis['eventos'].count { |e| e['tipo'] == 'dano' }).to eq(3)
    expect(misseis['dados']['usados']).to eq(3)
    ferido = mago.merge('id' => 'aliado', 'pv' => 25)
    cura = described_class.conjura('magia' => 'cure-wounds', 'circulo' => 1, 'conjurador' => mago, 'alvos' => [ferido], 'dados' => dados)
    evento = cura['eventos'].find { |e| e['tipo'] == 'cura' }
    expect(evento['pvDepois']).to eq([30, 25 + evento['quantia']].min)
    fe = described_class.conjura('magia' => 'shield-of-faith', 'circulo' => 1, 'conjurador' => mago, 'alvos' => [mago], 'dados' => dados)
    expect(fe['estadoNovo']['fichas'].first['status']).to include(include('id' => 'escudo_da_fe'))
  end

  it 'conjura as 5 magias pela semente, sem recusa, com o retrato novo e a conta dos dados' do
    entradas = {
      'bless' => { 'magia' => 'bless', 'circulo' => 1, 'conjurador' => mago, 'alvos' => [mago] },
      'fireball' => { 'magia' => 'fireball', 'circulo' => 3, 'conjurador' => mago, 'ponto' => { 'x' => 20, 'y' => 0 }, 'alvos' => [ogro] },
      'hex' => { 'magia' => 'hex', 'circulo' => 1, 'escolha' => 'sab', 'conjurador' => mago, 'alvos' => [ogro] },
      'shield' => { 'magia' => 'shield', 'circulo' => 1, 'conjurador' => mago, 'interrupcao' => { 'ataque' => { 'total' => 15, 'natural' => 13 } } },
      'moonbeam' => { 'magia' => 'moonbeam', 'circulo' => 2, 'conjurador' => mago, 'ponto' => { 'x' => 20, 'y' => 0 } },
    }
    entradas.each do |magia, entrada|
      saida = described_class.conjura(entrada.merge('dados' => dados))
      tipos = saida['eventos'].map { |e| e['tipo'] }
      expect(tipos.first).to eq('conjuracao'), "#{magia}: #{tipos}"
      expect(tipos).not_to include('recusa')
      expect(saida['estadoNovo']['fichas']).to be_an(Array)
      expect(saida['dados']).to include('inicio' => 0)
    end
  end

  it 'a mesma semente dá a mesma Bola de Fogo; o dano bate com o PV novo' do
    entrada = { 'magia' => 'fireball', 'circulo' => 3, 'conjurador' => mago, 'ponto' => { 'x' => 20, 'y' => 0 }, 'alvos' => [ogro], 'dados' => dados }
    a = described_class.conjura(entrada)
    expect(described_class.conjura(entrada)).to eq(a)
    dano = a['eventos'].find { |e| e['tipo'] == 'dano' }
    expect(a['dados']['usados']).to eq(9) # o d20 do TR + 8d6
    expect(a['estadoNovo']['fichas'].find { |f| f['id'] == 'o1' }['pv']).to eq(40 - dano['final'])
  end

  it 'a regra recusa como evento; o erro de código vira recusa com `erro`, sem derrubar o contexto' do
    expect(described_class.conjura('magia' => 'wish', 'conjurador' => mago, 'dados' => dados)['eventos'])
      .to eq([{ 'tipo' => 'recusa', 'motivo' => 'magia desconhecida: wish' }])
    curta = described_class.conjura('magia' => 'fireball', 'circulo' => 3, 'conjurador' => mago, 'ponto' => { 'x' => 20, 'y' => 0 },
                                    'alvos' => [ogro], 'dados' => { 'fila' => [10] })
    expect(curta['erro']).to include('a fila de dados acabou')
    expect(described_class.magias).to include('bless')
  end

  it 'aguenta chamadas de várias threads (um contexto, sob o Mutex)' do
    entrada = { 'magia' => 'fireball', 'circulo' => 3, 'conjurador' => mago, 'ponto' => { 'x' => 20, 'y' => 0 }, 'alvos' => [ogro], 'dados' => dados }
    esperado = described_class.conjura(entrada)
    resultados = Array.new(4) { Thread.new { described_class.conjura(entrada) } }.map(&:value)
    expect(resultados).to all(eq(esperado))
  end
end
