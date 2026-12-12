# frozen_string_literal: true

# O SOBREVIVENTE (14/10; L1.10, `sobrevivencia.md` §4.1 e §12): o personagem do jogo, criado do zero, um por conta em
# cada vila. Não é o `Character` do VTT (DD-01).
#
# As colunas do §12 entram todas aqui, para o L1.11 (as necessidades) e o L1.14 (a saúde e a morte) não mexerem no
# esquema ao mesmo tempo:
#   - `raca`/`sub_raca`: as chaves do `config/race_rules.yml` (o catálogo de Lafiga, DD-06);
#   - `tracos`: o que a sobrevivência lê da raça, copiado na criação (`deslocamento_ft`, `visao_no_escuro_ft`,
#     `resistencias`); mudar o catálogo depois não muda quem já nasceu;
#   - `atributos`: `{str, dex, con, int, wis, cha}` pela matriz padrão; `pericias`: as 2 proficientes;
#   - `molhado_ate`, `deitado_em`, `caido_em`, `morto_em`: em MINUTO DE JOGO do `Mundo` (a agenda conta assim);
#   - `protegido_ate`: em hora REAL (os 5 min de proteção ao voltar, §7);
#   - `corpo_min_online`: os minutos online do dono que o corpo já contou (DD-03);
#   - `come_da_pilha`: o jogador autorizou comer da pilha offline (§7); nasce desligado.
class CreateSobreviventes < ActiveRecord::Migration[6.0]
  def change
    create_table :sobreviventes do |t|
      t.references :vila, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :nome, null: false
      t.jsonb :aparencia, null: false, default: {}
      t.string :raca, null: false
      t.string :sub_raca
      t.jsonb :tracos, null: false, default: {}
      t.jsonb :atributos, null: false, default: {}
      t.jsonb :pericias, null: false, default: []
      t.integer :proficiencia, null: false, default: 2
      t.integer :pv, null: false
      t.integer :pv_max, null: false
      t.integer :dados_de_vida, null: false, default: 1
      t.integer :exaustao, null: false, default: 0
      t.integer :meios_dias_sem_comer, null: false, default: 0
      t.integer :agua_ml_hoje, null: false, default: 0
      t.integer :horas_vividas_sem_descanso, null: false, default: 0
      t.integer :periodos_seguidos, null: false, default: 0
      t.bigint :molhado_ate
      t.bigint :deitado_em
      t.bigint :caido_em
      t.bigint :morto_em
      t.integer :corpo_min_online, null: false, default: 0
      t.boolean :come_da_pilha, null: false, default: false
      t.datetime :protegido_ate
      t.timestamps
    end
    add_index :sobreviventes, [:vila_id, :user_id], unique: true
  end
end
