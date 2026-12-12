# frozen_string_literal: true

namespace :vila do
  namespace :telemetria do
    desc 'Imprime os cinco painéis da primeira noite. Uso: bin/rails "vila:telemetria:paineis[VILA_ID]"'
    task :paineis, [:vila_id] => :environment do |_tarefa, args|
      vila = Vila.find(args[:vila_id])
      paineis = Sobreviventes::PaineisDaTelemetria.call(vila)
      puts "Vila #{vila.id} — primeira noite"
      paineis.each do |nome, valores|
        puts "#{nome}:"
        valores.each { |chave, valor| puts "  #{chave}: #{valor.inspect}" }
      end
    end
  end
end
