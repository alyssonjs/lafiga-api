# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'vila:telemetria:paineis' do
  include ActiveSupport::Testing::TimeHelpers

  it 'conta os passos fechados e o abandono no funil impresso' do
    travel_to(Time.utc(2026, 10, 19, 12)) do
      vila = create(:vila)
      s = create(:sobrevivente, vila: vila)
      minuto = 720
      %w[tut_passo_abriu tut_passo_fechou tut_saiu].each do |evento|
        VilaTelemetria.create!(vila: vila, sobrevivente: s, evento: evento, passo: 'P00-vau', minuto: minuto,
                              t_real_s: 10, online: 1, modo: 'completo', dados: {}, criado_em: Time.current)
      end
      Rails.application.load_tasks unless Rake::Task.task_defined?('vila:telemetria:paineis')
      expect { Rake::Task['vila:telemetria:paineis'].invoke(vila.id) }
        .to output(/P00.*chegaram=>1.*fecharam=>1.*abandonaram=>1/).to_stdout
    end
  end

  it 'separa quem chegou depois das 19h e conta a água e o fogo da manhã' do
    travel_to(Time.utc(2026, 10, 19, 12)) do
      mundo = create(:mundo, epoca_em: Time.current, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: mundo.group)
      cedo = create(:sobrevivente, vila: vila, tutorial: { 'chegada_ms' => Mundo::Relogio.ms(Time.current) })
      travel_to(Time.current + 11.minutes) # 11 min reais x 40 = 440 min de jogo: 19h20
      tarde = create(:sobrevivente, vila: vila, user: create(:user), tutorial: { 'chegada_ms' => Mundo::Relogio.ms(Time.current) })
      { cedo => { agua_ml: 3000, minutos_ate_fogo: 8 }, tarde => { agua_ml: 1000, minutos_ate_fogo: nil } }.each do |s, d|
        VilaTelemetria.create!(vila: vila, sobrevivente: s, evento: 'tut_manha', minuto: 1680, t_real_s: 1, online: 1,
                              modo: 'completo', dados: d.merge(vivo: true), criado_em: Time.current)
      end
      paineis = Sobreviventes::PaineisDaTelemetria.call(vila)
      expect(paineis[:sobrevivencia][:por_chegada]).to eq('ate_as_19h' => { chegaram: 1, vivos: 1 },
                                                          'depois_das_19h' => { chegaram: 1, vivos: 1 })
      expect(paineis[:agua_as_4h]).to eq(chegaram: 2, com_3_l: 1)
      expect(paineis[:minutos_ate_fogo]).to include(amostras: 1, mediana: 8, ate_10: 1)
    end
  end
end
