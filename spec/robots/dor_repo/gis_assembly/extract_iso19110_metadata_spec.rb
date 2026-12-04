# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Robots::DorRepo::GisAssembly::ExtractIso19110Metadata do
  subject(:perform) { test_perform(robot, druid) }

  let(:robot) { described_class.new }

  let(:process_response) { instance_double(Dor::Services::Response::Process, status: 'queued') }
  let(:workflow_response) { instance_double(Dor::Services::Response::Workflow, process_for_recent_version: process_response) }
  let(:workflow_client) { instance_double(Dor::Services::Client::ObjectWorkflow, create: true, find: workflow_response) }
  let(:process_client) { instance_double(Dor::Services::Client::Process, update: nil, update_error: nil) }
  let(:object_client) { instance_double(Dor::Services::Client::Object, workflow: workflow_client, find: cocina_model, update: true) }
  let(:staging_dir) { File.join(DruidTools::Druid.new(namespaceless_druid, File.join(fixture_dir, 'stage')).path, 'content') }
  let(:namespaceless_druid) { druid.delete_prefix('druid:') }
  let(:cocina_model) do
    build(:dro, id: druid).new(
      structural: {
        contains: [
          {
            type: 'https://cocina.sul.stanford.edu/models/resources/object',
            externalIdentifier: 'https://cocina.sul.stanford.edu/fileset/1234',
            label: 'Fileset 1',
            version: 1,
            structural: {
              contains: [
                {
                  type: 'https://cocina.sul.stanford.edu/models/file',
                  externalIdentifier: 'https://cocina.sul.stanford.edu/file/1',
                  label: esri_filename,
                  filename: esri_filename,
                  version: 1,
                  hasMimeType: 'application/xml',
                  administrative: { publish: true, sdrPreserve: true, shelve: true },
                  access: { view: 'world', download: 'world' },
                  hasMessageDigests: []
                }
              ] + existing_files
            }
          }
        ],
        hasMemberOrders: [],
        isMemberOf: ['druid:rz415nf2825']
      },
      access: cocina_object_access
    )
  end
  let(:esri_filename) { '' }
  # Records the object already has beyond the ESRI metadata, as it would after an earlier accession
  let(:existing_files) { [] }
  let(:cocina_object_access) do
    {
      view: 'world',
      download: 'world',
      controlledDigitalLending: false
    }
  end

  # A record left by an earlier accession, whose size and digests describe the file as it was then
  def stale_record(filename)
    {
      type: 'https://cocina.sul.stanford.edu/models/file',
      externalIdentifier: "https://cocina.sul.stanford.edu/file/stale-#{filename}",
      label: filename,
      filename:,
      size: 1,
      version: 1,
      hasMimeType: 'application/xml',
      use: 'derivative',
      administrative: { publish: true, sdrPreserve: false, shelve: true },
      access: { view: 'world', download: 'world' },
      hasMessageDigests: [{ type: 'md5', digest: 'd41d8cd98f00b204e9800998ecf8427e' }]
    }
  end

  def filenames(cocina)
    cocina.structural.contains.first.structural.contains.map(&:filename)
  end

  # Get rid of any generated XML files
  def cleanup
    Dir.glob("#{staging_dir}/*-iso*.xml").each { |f| File.delete(f) }
  end

  before do
    cleanup
    allow(Dor::Services::Client).to receive(:object).with(druid).and_return(object_client)
    allow(workflow_client).to receive(:process).with('extract-iso19110-metadata').and_return(process_client)
    perform
  end

  after { cleanup }

  context 'with ESRI metadata for a shapefile' do
    let(:druid) { 'druid:cv676dy5796' }
    let(:esri_filename) { 'WATER_BODY.shp.xml' }

    it 'generates an ISO 19110 XML document' do
      expect(File).to exist(File.join(staging_dir, 'WATER_BODY-iso19110.xml'))
      expect(object_client).to have_received(:update) do |args|
        file = args[:params].structural.contains.first.structural.contains.last
        expect(file.filename).to eq 'WATER_BODY-iso19110.xml'
      end
    end

    it 'adds one record for the ISO 19110 XML document' do
      expect(object_client).to have_received(:update) do |args|
        expect(filenames(args[:params])).to eq ['WATER_BODY.shp.xml', 'WATER_BODY-iso19110.xml']
      end
    end

    context 'when the object already lists the ISO 19110 XML document' do
      let(:existing_files) { [stale_record('WATER_BODY-iso19110.xml'), stale_record('WATER_BODY-iso19139.xml')] }

      it 'replaces that record instead of adding a second one' do
        expect(object_client).to have_received(:update) do |args|
          expect(filenames(args[:params])).to eq ['WATER_BODY.shp.xml', 'WATER_BODY-iso19139.xml', 'WATER_BODY-iso19110.xml']
          new_record = args[:params].structural.contains.first.structural.contains.last
          expect(new_record.externalIdentifier).not_to eq 'https://cocina.sul.stanford.edu/file/stale-WATER_BODY-iso19110.xml'
          expect(new_record.size).to eq File.size(File.join(staging_dir, 'WATER_BODY-iso19110.xml'))
        end
      end
    end
  end

  context 'with ESRI metadata for a geoTIFF' do
    let(:druid) { 'druid:qt609tt2964' }
    let(:esri_filename) { '26257_e.tif.xml' }

    it 'does not generate an ISO 19110 XML document' do
      expect(File).not_to exist(File.join(staging_dir, '26257_e-iso19110.xml'))
    end
  end

  context 'with ESRI metadata for a geoJSON' do
    let(:druid) { 'druid:vx813cc5549' }
    let(:esri_filename) { 'CLOWNS_OF_AMERICA.geojson.xml' }

    it 'generates an ISO 19110 XML document' do
      expect(File).to exist(File.join(staging_dir, 'CLOWNS_OF_AMERICA-iso19110.xml'))
    end
  end

  context 'without ESRI metadata' do
    let(:druid) { 'druid:bb045mm1234' }
    let(:esri_filename) { 'somefile.txt' }

    it 'skips the step without updating the object' do
      expect(perform).to be_a(LyberCore::ReturnState)
      expect(perform.status).to eq 'skipped'
      expect(perform.note).to eq 'bb045mm1234 has no ESRI metadata file in staging'
      expect(object_client).not_to have_received(:update)
    end
  end
end
