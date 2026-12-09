# frozen_string_literal: true

module GisRobotSuite
  # The extent of a dataset in EPSG:4326 decimal degrees, computed from the data itself.
  #
  # West is greater than east when the extent crosses the antimeridian, as cocina, ISO 19139,
  # FGDC and Solr's ENVELOPE all expect; see Antimeridian.
  #
  # extract-iso19139-metadata computes it and writes it into the ISO 19139 record, which is
  # where extract-fgdc-metadata and generate-descriptive read it from, so that every copy of
  # the extent SDR publishes is this one rather than whatever ArcGIS recorded.
  BoundingBox = Data.define(:west, :east, :north, :south) do
    # Pick the calculator from the data staged: a vector if there is a shapefile or GeoJSON,
    # otherwise a raster if there is a GeoTIFF.
    #
    # @param rootdir [String] the druid's staging directory, holding content/
    # @param esri_ng [Nokogiri::XML::Document] the ArcGIS metadata, for a projection to fall back
    #   on when the data declares none
    # @return [BoundingBox]
    def self.from_data(rootdir:, esri_ng:, logger:, bare_druid:)
      content_dir = "#{rootdir}/content"
      calculator = if Dir.glob("#{content_dir}/*.{shp,geojson}").any?
                     VectorBoundingBox
                   elsif Dir.glob("#{content_dir}/*.tif").any?
                     RasterBoundingBox
                   else
                     raise "bounding box: #{bare_druid} has no shapefile, GeoJSON or GeoTIFF in #{content_dir} to derive one from"
                   end

      calculator.new(rootdir:, esri_ng:, logger:, bare_druid:).bounding_box
    end

    def initialize(west:, east:, north:, south:)
      north, south = [north, south].map { |latitude| clamp_latitude(latitude) }
      unless north >= south && [north, south].all? { |latitude| latitude.between?(-90, 90) } &&
             [west, east].all? { |longitude| longitude.between?(-180, 180) }
        raise ArgumentError, "invalid bounding box: is not (#{north} >= #{south} within [-90, 90] " \
                             "and #{west}, #{east} within [-180, 180])"
      end

      super
    end

    def crosses_antimeridian?
      west > east
    end

    # One bound as fixed-point decimal degrees, for writing into metadata.
    #
    # Float#to_s writes anything under 0.0001 in scientific notation, e.g. 2.3e-06, which ISO 19139's
    # gco:Decimal (xs:decimal) does not allow. Reprojection leaves values like that for edges on the
    # equator or the prime meridian. Seven places is about a centimetre; trailing zeros are dropped.
    #
    # @param bound [Symbol] :west, :east, :north or :south
    # @return [String]
    def formatted(bound)
      format('%.7f', to_h.fetch(bound)).sub(/\.?0+\z/, '').sub(/\A-0\z/, '0')
    end

    private

    # World layers deposited in WGS84 can reach a hair beyond a pole, such as 90.0000002,
    # which will throw errors (in addition to being impossible). This isn't a GDAL
    # artifact or bug, it's actually stored in the Shapefile header in some older ESRI data.
    # 0.00001° is a little over a meter; anything that small can be ignored and the value
    # coerced to 90. If it's more than that there's probably something else at work like
    # a bad CRS value; we should let it error so we can investigate.
    def clamp_latitude(latitude)
      (latitude.abs - 90).between?(0, 1e-5) ? latitude.clamp(-90.0, 90.0) : latitude
    end
  end
end
