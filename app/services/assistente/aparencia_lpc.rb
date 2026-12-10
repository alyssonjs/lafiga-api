# frozen_string_literal: true

module Assistente
  # A APARÊNCIA no LPC que o Zaragod sugere ao criar um aliado ou um monstro (10/12/2026).
  #
  # As opções vêm de `config/lpc_aparencia.json`, extraídas do front (`sprites/lpcOpcoes.ts`, `lpcMonstros.ts`,
  # `lpcCriaturas.ts`): peles, olhos, cores e tipos de cabelo, barbas, sobrancelhas, expressões e os modelos de
  # monstro. O que vier fora da lista cai no padrão, com um aviso; nada aqui barra a criação.
  #
  #   AparenciaLpc.do_aliado(h, raca_nome) # => [{ 'gender' => ..., 'earType' => ..., 'lpc' => {...} }, avisos]
  #   AparenciaLpc.do_monstro(h)           # => ['goblin', avisos]
  module AparenciaLpc
    module_function

    ARQUIVO = Rails.root.join('config/lpc_aparencia.json')
    COR_HEX = /\A#\h{6}\z/
    CORES_DA_ROUPA = { 'primaria' => 'primary', 'secundaria' => 'secondary', 'destaque' => 'accent',
                       'couro' => 'leather', 'metal' => 'metal' }.freeze
    ROUPA_PADRAO = { 'primary' => '#8A8FA0', 'secondary' => '#C0392B', 'accent' => '#DAA520',
                     'leather' => '#6B4226', 'metal' => '#9A9AAA' }.freeze

    def opcoes
      @opcoes ||= JSON.parse(File.read(ARQUIVO, encoding: 'UTF-8')).freeze
    end

    def ids(chave)
      v = opcoes[chave]
      v.is_a?(Hash) ? v.keys : v.map { |o| o.is_a?(Hash) ? o['id'] : o }
    end

    # O texto das opções para o prompt (cacheado junto das regras).
    def texto_das_opcoes
      @texto_das_opcoes ||= <<~TEXTO
        APARÊNCIA (os sprites LPC do site). Sempre sugira uma, coerente com a raça, a classe e o papel.
        ALIADO, em `aliado.aparencia`:
        - genero: masculine | feminine
        - pele: #{ids('peles').join(', ')} (as de fantasia e os pelos só para raças que pedem)
        - olhos: #{ids('olhos').join(', ')}
        - cabelo: #{ids('cabelos').join(', ')} (ou null para careca)
        - cor_do_cabelo e cor_da_barba: #{ids('cores_do_cabelo').join(', ')}
        - barba (ou null): #{ids('barbas').join(', ')}
        - sobrancelhas (ou null): #{ids('sobrancelhas').join(', ')}
        - expressao (o tipo do rosto): #{ids('expressoes').join(', ')}
        - cores_da_roupa (hex #RRGGBB): primaria, secundaria, destaque, couro, metal. A roupa é a da classe.
        MONSTRO, em `monstro.aparencia.modelo`: o sprite mais parecido entre #{ids('modelos_de_monstro').join(', ')}.
      TEXTO
    end

    # A raça do site no corpo do LPC (o espelho de `raceToEarType`, em `chibi/constants.ts`).
    def ear_type(raca)
      r = raca.to_s.downcase.strip
      return 'aarakocra' if r.include?('aarakocra')
      return 'tabaxi' if r.include?('tabaxi')
      return 'minotaur' if r.include?('minotaur')
      return 'centaur' if r.include?('centaur')
      return 'halfElf' if ['meio-elfo', 'half-elf', 'half_elf', 'meio elfo'].any? { |x| r.include?(x) }
      return 'elf' if r.include?('elf')
      return 'halfOrc' if r.include?('orc')
      return 'tiefling' if r.include?('tiefling')
      return 'dragonborn' if r.include?('dragon') || r.include?('draconato')
      return 'dwarf' if r.include?('dwarf') || r.include?('anao') || r.include?('anão')
      return 'gnome' if r.include?('gnome') || r.include?('gnomo')
      return 'halfling' if r.include?('halfling')

      'human'
    end

    def do_aliado(h, raca_nome)
      h = h.is_a?(Hash) ? h.stringify_keys : {}
      avisos = []
      pega = lambda do |campo, chave, padrao, nulo: false|
        v = h[campo]
        next (nulo ? nil : padrao) if v.blank?
        next v.to_s if ids(chave).include?(v.to_s)

        avisos << "aparência: #{campo} '#{v}' não existe no LPC; ficou #{padrao || 'sem'}."
        padrao
      end
      genero = %w[masculine feminine].include?(h['genero'].to_s) ? h['genero'].to_s : 'masculine'
      cabelo = pega.call('cabelo', 'cabelos', nil, nulo: true)
      cor_do_cabelo = pega.call('cor_do_cabelo', 'cores_do_cabelo', 'dark_brown')
      roupa = ROUPA_PADRAO.merge(
        CORES_DA_ROUPA.to_h do |pt, en|
          v = h.dig('cores_da_roupa', pt).to_s
          [en, v.match?(COR_HEX) ? v.upcase : ROUPA_PADRAO[en]]
        end
      )
      lpc = {
        'v' => 1, 'pele' => pega.call('pele', 'peles', 'light'), 'olhos' => pega.call('olhos', 'olhos', 'brown'),
        'cabelo' => cabelo, 'corDoCabelo' => cor_do_cabelo,
        'barba' => pega.call('barba', 'barbas', nil, nulo: true),
        'corDaBarba' => pega.call('cor_da_barba', 'cores_do_cabelo', nil, nulo: true),
        'sobrancelhas' => pega.call('sobrancelhas', 'sobrancelhas', nil, nulo: true),
        'expressao' => pega.call('expressao', 'expressoes', nil, nulo: true),
        'conjunto' => 'classe', 'pecas' => [], 'acessorios' => [], 'peleDeUrso' => nil
      }
      [{ 'gender' => genero, 'earType' => ear_type(raca_nome), 'outfitColors' => roupa, 'lpc' => lpc }, avisos]
    end

    def do_monstro(h)
      modelo = (h.is_a?(Hash) ? h.stringify_keys['modelo'] : nil).to_s.strip.downcase
      return [nil, []] if modelo.empty?
      return [modelo, []] if ids('modelos_de_monstro').include?(modelo)

      [nil, ["aparência: o modelo '#{modelo}' não existe no LPC; o sprite sai pelo nome."]]
    end
  end
end
