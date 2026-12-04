# frozen_string_literal: true

require 'rails_helper'

# As imagens dos anexos (04/12/2026): cada uma ganha a referência `anexo:N` para o ZaraGod pôr numa página da Wiki;
# as fotos JPEG de dentro de um PDF também.
RSpec.describe Assistente::Anexos do
  let(:jpeg) { "\xFF\xD8\xFF\xE0".b + ('x' * 300) }
  let(:png) { "\x89PNG\r\n\x1A\n".b + ('y' * 50) }
  let(:base64) { ->(bytes) { Base64.strict_encode64(bytes) } }

  def pdf_com(*imagens)
    corpo = +"%PDF-1.4\n".b
    imagens.each_with_index do |(dados, lado, cor), i|
      corpo << "#{i + 4} 0 obj\n<< /Type /XObject /Subtype /Image /Width #{lado} /Height #{lado} " \
               "/ColorSpace /#{cor || 'DeviceRGB'} /BitsPerComponent 8 /Filter /DCTDecode /Length #{dados.bytesize} >>\n" \
               "stream\n".b << dados << "\nendstream\nendobj\n".b
    end
    corpo << "%%EOF\n".b
  end

  it 'a imagem anexada vira anexo:1, com os bytes guardados para a Wiki' do
    lidos = described_class.new([{ nome: 'solarius.png', dados: base64.(png) }])
    blocos = lidos.blocos
    expect(blocos.map { |b| b[:type] }).to eq(%w[text image])
    expect(blocos.first[:text]).to include('`anexo:1`', 'solarius.png')
    expect(lidos.imagens).to eq(1 => { bytes: png, tipo: 'image/png', nome: 'solarius.png' })
  end

  it 'do PDF tira só as fotos JPEG RGB grandes (nem miniatura, nem CMYK)' do
    pdf = pdf_com([jpeg, 200], [jpeg, 50], [jpeg, 300, 'DeviceCMYK'], [jpeg + 'z', 150])
    lidos = described_class.new([{ nome: 'deuses.pdf', dados: base64.(pdf) }])
    blocos = lidos.blocos
    expect(blocos.first[:type]).to eq('document')
    expect(lidos.imagens.keys).to eq([1, 2])
    expect(lidos.imagens[2][:bytes]).to eq(jpeg + 'z')
    expect(blocos[1][:text]).to include('A foto 1 de dentro do PDF deuses.pdf', '`anexo:1`')
  end
end
