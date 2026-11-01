# frozen_string_literal: true

require 'test_helper'
require 'minitest/spec'
require 'minitest/autorun'
require 'helpers/minitest_spec_helper'

describe DataCycleCore::MasterData::DataConverter do
  include DataCycleCore::MinitestSpecHelper

  subject do
    DataCycleCore::MasterData::DataConverter
  end

  def implies(a, b)
    a ? b : true
  end

  describe 'long geometries' do
    it 'tells a geometry that runs to many points from a point and from text that only looks like WKT' do
      assert_equal 'LineString', subject.long_geometry('LINESTRING Z (8.18 52.06 70.0, 8.19 52.07 71.0)').geometry_type.type_name
      assert_equal 'MultiPolygon', subject.long_geometry('MULTIPOLYGON (((0 0, 1 0, 1 1, 0 0)))').geometry_type.type_name
      # a point stays short, and a title "POLYGON (Live)" does not parse
      assert_nil subject.long_geometry('POINT (8.18 52.06)')
      assert_nil subject.long_geometry('POLYGON (Live)')
      assert_nil subject.long_geometry(nil)
      assert_nil subject.long_geometry(42)
    end
  end

  describe 'convert key' do
    it 'does not touch key items' do
      assert_nil(subject.convert_to_type('key', nil))
      uuid = SecureRandom.uuid

      assert_equal(uuid, subject.convert_to_type('key', uuid))
    end
  end

  describe 'convert booleans' do
    it 'converts properly booleans to strings' do
      test_cases = [true, false, 'true', 'false', '    true     ']
      test_cases.each do |test_case|
        converted_data = subject.boolean_to_string(test_case)

        assert_includes(['true', 'false'], converted_data)
      end
    end

    it 'converts properly to booleans' do
      test_cases = [true, false, 'true', 'false', '    true     ']
      test_cases.each do |test_case|
        converted_data = subject.string_to_boolean(test_case)

        assert_includes([true.class, false.class], converted_data.class)
      end
    end

    it 'handles nil correctly when converting a string to a boolean' do
      assert_nil(subject.string_to_boolean(nil))
    end

    it 'handles nil correctly when converting a boolean to a string' do
      assert_nil(subject.boolean_to_string(nil))
    end

    it 'throws an exception when a string fails to be converted to a boolean' do
      test_cases = ['XXX', 503, 59.0]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.string_to_boolean(test_case) }
      end
    end

    it 'string_to_boolean can be called again and gives the same result' do
      test_cases = [true, false, 'true', 'false']

      test_cases.each do |test_case|
        assert_equal(subject.string_to_boolean(test_case), subject.string_to_boolean(subject.string_to_boolean(test_case)))
      end
    end

    it 'boolean_to_string can be called again and gives the same result' do
      test_cases = [true, false, 'true', 'false']

      test_cases.each do |test_case|
        assert_equal(subject.boolean_to_string(test_case), subject.boolean_to_string(subject.boolean_to_string(test_case)))
      end
    end

    it 'throws an exception when a boolean can not be converted to a string' do
      test_cases = ['XXX', 503, 59.0]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.boolean_to_string(test_case) }
      end
    end
  end

  describe 'convert geo objects' do
    it 'converts wkt_strings to geographic objects' do
      factory3d = RGeo::Geographic.spherical_factory(srid: 4326, has_z_coordinate: true)
      point = factory3d.point(12.3, 40.344)
      line = factory3d.line_string([factory3d.point(1.0, 2.0), factory3d.point(1.5, 2.5)])
      line3d = factory3d.line_string([factory3d.point(1.0, 1.0, 1.0), factory3d.point(1.5, 1.5, 1.5)])
      wkt_string = 'POINT Z (10.0 47.0 0.0)'
      wkt_string3d = 'POINT Z (10.0 47.0 200.0)'
      [point, line, line3d, wkt_string, wkt_string3d].each do |test_case|
        converted_data = subject.string_to_geographic(test_case)

        assert_includes(converted_data.methods, :geometry_type)
        assert(implies(test_case.instance_of?(converted_data.class), test_case == converted_data))
        assert(implies(test_case.class != converted_data.class, test_case == converted_data.to_s))
      end
    end

    it 'converts geographic data to strings' do
      factory3d = RGeo::Geographic.spherical_factory(srid: 4326, has_z_coordinate: true)
      point = factory3d.point(12.3, 40.344)
      line = factory3d.line_string([factory3d.point(1.0, 2.0), factory3d.point(1.5, 2.5)])
      line3d = factory3d.line_string([factory3d.point(1.0, 1.0, 1.0), factory3d.point(1.5, 1.5, 1.5)])
      wkt_string = 'POINT (10.0 47.0)'
      wkt_string3d = 'POINT Z (10.0 47.0 200.0)'
      [point, line, line3d, wkt_string, wkt_string3d].each do |test_case|
        converted_data = subject.geographic_to_string(test_case)

        assert_equal(test_case.to_s, converted_data)
      end
    end

    # TODO: test for wkt11

    it 'handles nil correctly when converting a string to a geographic object' do
      assert_nil(subject.string_to_geographic(nil))
    end

    it 'handles nil correctly when converting a geographic object to a string' do
      assert_nil(subject.geographic_to_string(nil))
    end

    it 'throws an exception when wkt_string can not be converted to a geographic object' do
      test_cases = ['POINT (10.0 47.0', 'POINT (10.0 47.X0', 'POINT (10.0)', 'POINT Z (10.0)', 'POINT (10.0, 10.0, 200.0)', 5]

      test_cases.each do |test_case|
        assert_raises(RGeo::Error::ParseError) { subject.string_to_geographic(test_case) }
      end
    end

    it 'throws an exception when geographic object is not valid' do
      test_cases = ['POINT (10.0 47.0', 'POINT (10.0 47.X0', 'POINT (10.0)', 'POINT Z (10.0)', 'POINT (10.0, 10.0, 200.0)', 6]

      test_cases.each do |test_case|
        assert_raises(RGeo::Error::ParseError) { subject.geographic_to_string(test_case) }
      end
    end

    it 'string_to_geographic can be called again and gives the same result' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      point = factory.point(12.3, 40.344)
      line = factory.line_string([factory.point(1.0, 2.0), factory.point(1.5, 2.5)])
      factory3d = RGeo::Geographic.spherical_factory(srid: 4326, has_z_coordinate: true)
      line3d = factory3d.line_string([factory3d.point(1.0, 1.0, 1.0), factory3d.point(1.5, 1.5, 1.5)])
      wkt_string = 'POINT (10.0 47.0)'
      wkt_string3d = 'POINT Z (10.0 47.0 200.0)'

      [point, line, line3d, wkt_string, wkt_string3d].each do |test_case|
        assert_equal(subject.string_to_geographic(test_case), subject.string_to_geographic(subject.string_to_geographic(test_case)))
      end
    end

    it 'geographic_to_string can be called again and gives the same result' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      point = factory.point(12.3, 40.344)
      line = factory.line_string([factory.point(1.0, 2.0), factory.point(1.5, 2.5)])
      factory3d = RGeo::Geographic.spherical_factory(srid: 4326, has_z_coordinate: true)
      line3d = factory3d.line_string([factory3d.point(1.0, 1.0, 1.0), factory3d.point(1.5, 1.5, 1.5)])
      wkt_string = 'POINT (10.0 47.0)'
      wkt_string3d = 'POINT Z (10.0 47.0 200.0)'

      [point, line, line3d, wkt_string, wkt_string3d].each do |test_case|
        assert_equal(subject.geographic_to_string(test_case), subject.geographic_to_string(subject.geographic_to_string(test_case)))
      end
    end
  end

  describe 'convert datetime objects' do
    it 'converts string to datetime objects' do
      test_cases = [Time.now.getlocal, Time.zone.now, Time.now.getlocal.to_s, Time.zone.now.to_s, '01.01.2018', '01.01.2018 10:30']
      test_cases.each do |test_case|
        converted_data = subject.string_to_datetime(test_case)

        assert(converted_data.acts_like?(:time))
        assert(implies(test_case.instance_of?(converted_data.class), test_case == converted_data))
      end
    end

    it 'converts datetime data to strings' do
      test_cases = [Time.now.getlocal, Time.zone.now, Time.now.getlocal.to_s, Time.zone.now.to_s, '01.01.2018', '01.01.2018 10:30']
      test_cases.each do |test_case|
        converted_data = subject.datetime_to_string(test_case)

        assert_equal(test_case.to_s, converted_data)
      end
    end

    it 'handles nil correctly when converting a string to a datetime object' do
      assert_nil(subject.string_to_datetime(nil))
    end

    it 'handles nil correctly when converting a datetime object to a string' do
      assert_nil(subject.datetime_to_string(nil))
    end

    it 'throws an exception when string can not be converted to a datetime object' do
      test_cases = ['servas', 5, 5.5]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.string_to_datetime(test_case) }
      end
    end

    it 'throws an exception when datetime object is not valid' do
      test_cases = ['servas', 5, 5.5]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.datetime_to_string(test_case) }
      end
    end

    it 'string_to_datetime can be called again and gives the same result' do
      test_cases = [Time.now.getlocal, Time.zone.now, Time.now.getlocal.to_s, Time.zone.now.to_s, '01.01.2018', '01.01.2018 10:30']

      test_cases.each do |test_case|
        assert_equal(subject.string_to_datetime(test_case), subject.string_to_datetime(subject.string_to_datetime(test_case)))
      end
    end

    it 'datetime_to_string can be called again and gives the same result' do
      test_cases = [Time.now.getlocal, Time.zone.now, Time.now.getlocal.to_s, Time.zone.now.to_s, '01.01.2018', '01.01.2018 10:30']

      test_cases.each do |test_case|
        assert_equal(subject.datetime_to_string(test_case), subject.datetime_to_string(subject.datetime_to_string(test_case)))
      end
    end
  end

  describe 'convert date objects' do
    it 'converts string to date objects' do
      test_cases = [Date.current, Time.current.to_date, Date.current.to_s, '01.01.2018', '1-1-2018']
      test_cases.each do |test_case|
        converted_data = subject.string_to_date(test_case)

        assert(converted_data.acts_like?(:date))
        assert(implies(test_case.instance_of?(converted_data.class), test_case == converted_data))
      end
    end

    it 'converts date data to strings' do
      test_cases = [Date.current, Time.current.to_date, Date.current.to_s, '01.01.2018', '1-1-2018']
      test_cases.each do |test_case|
        converted_data = subject.date_to_string(test_case)

        assert_equal(test_case.to_s, converted_data)
      end
    end

    it 'handles nil correctly when converting a string to a date object' do
      assert_nil(subject.string_to_date(nil))
    end

    it 'handles nil correctly when converting a date object to a string' do
      assert_nil(subject.date_to_string(nil))
    end

    it 'throws an exception when string can not be converted to a date object' do
      test_cases = ['servas', 5, 5.5]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.string_to_date(test_case) }
      end
    end

    it 'throws an exception when date object is not valid' do
      test_cases = ['servas', 5, 5.5]

      test_cases.each do |test_case|
        assert_raises(ArgumentError) { subject.date_to_string(test_case) }
      end
    end

    it 'string_to_date can be called again and gives the same result' do
      test_cases = [Date.current, Time.current.to_date, Date.current.to_s, '01.01.2018', '1-1-2018']

      test_cases.each do |test_case|
        assert_equal(subject.string_to_date(test_case), subject.string_to_date(subject.string_to_date(test_case)))
      end
    end

    it 'date_to_string can be called again and gives the same result' do
      test_cases = [Date.current, Time.current.to_date, Date.current.to_s, '01.01.2018', '1-1-2018']

      test_cases.each do |test_case|
        assert_equal(subject.date_to_string(test_case), subject.date_to_string(subject.date_to_string(test_case)))
      end
    end
  end

  describe 'convert string to strings' do
    it 'normalizes unicode' do
      a = "Henry\u2163"
      b = 'HenryIV'

      assert_not_equal subject.string_to_string(a), subject.string_to_string(b)
    end

    it 'normalizes html entites' do
      a = '<p>Gr&uuml;&szlig;e aus M&uuml;nchen &amp; K&ouml;ln! Caf&eacute; &agrave; la carte kostet 12&nbsp;&euro;. Temperatur: 23&deg;C. &mdash; Mathe: 5 &lt; 10 &amp;&amp; 10 &gt; 5. Copyright &copy; 2026.</p>'
      b = "<p>Grüße aus München & Köln! Café à la carte kostet 12\u00A0€. Temperatur: 23°C. — Mathe: 5 < 10 && 10 > 5. Copyright © 2026.</p>"

      assert_equal subject.string_to_string(a, 'full'), subject.string_to_string(b)
    end

    it 'convert surrogate pair entities to utf8 character' do
      input = '&#55357;&#56787; &#55357;&#56525; &#55357;&#57037;'

      assert_equal '🗓 📍 🛍', subject.string_to_string(input)
    end

    it 'convert multiple surrogate pairs inside text' do
      input = '<p>&#55357;&#56787; 14. Mai<br>&#55357;&#56525; Ort</p>'

      assert_equal '<p>🗓 14. Mai<br>📍 Ort</p>', subject.string_to_string(input)
    end

    it 'works with html entities and surrogate pairs together' do
      input = '<p>Genie&szlig;t &#55357;&#56787; den Tag</p>'

      assert_equal '<p>Genießt 🗓 den Tag</p>', subject.string_to_string(input)
    end

    it 'keeps string valid utf8' do
      input = '&#55357;&#56787;'
      output = subject.string_to_string(input)

      assert_predicate output, :valid_encoding?
      assert_equal Encoding::UTF_8, output.encoding
    end

    it 'converts NFD to NFC correctly' do
      nfd_string = "Fa\u0308hre u\u0308ber O\u0308l bringt su\u0308ße Cre\u0300me bru\u0302le\u0301e fu\u0308r Sen\u0303or Mun\u0303oz nach Sa\u0303o Paulo."
      expected_nfc = 'Fähre über Öl bringt süße Crème brûlée für Señor Muñoz nach São Paulo.'

      normalized = subject.string_to_string(nfd_string)

      assert_equal normalized, expected_nfc
      assert_equal normalized.bytes, expected_nfc.bytes
    end

    it 'keeps NFC unchanged when normalized again' do
      nfc_string = 'Fähre über Öl bringt süße Crème brûlée für Señor Muñoz nach São Paulo.'
      expected_nfc = 'Fähre über Öl bringt süße Crème brûlée für Señor Muñoz nach São Paulo.'

      normalized = subject.string_to_string(nfc_string)

      assert_equal normalized, expected_nfc
      assert_equal normalized.bytes, expected_nfc.bytes
    end

    it 'normalizes mixed NFD/NFC to NFC correctly' do
      mixed = "Fähre u\u0308ber Öl bringt su\u0308ße Crème bru\u0302lée für Señor Muñoz nach São Paulo."
      expected_nfc = 'Fähre über Öl bringt süße Crème brûlée für Señor Muñoz nach São Paulo.'

      normalized = subject.string_to_string(mixed)

      assert_equal normalized, expected_nfc
      assert_equal normalized.bytes, expected_nfc.bytes
    end

    it 'keep specific unicode characters' do
      a = 'm²'

      assert_equal a, subject.string_to_string(a)
    end

    it 'normalizes multiple blank spaces to single space' do
      a = ' Henry  I      V        '
      b = 'Henry I V'

      assert_equal subject.string_to_string(a), subject.string_to_string(b)
    end

    it 'normalizes blank lines at the start and end of text' do
      a = '<p><br></p><p><br></p>Henry<p><br></p>I<p><br></p>V<p><br></p><p><br></p><p><br></p>'
      b = 'Henry<p><br></p>I<p><br></p>V'

      assert_equal b, subject.string_to_string(a)
    end

    it 'normalizes blank lines with whitespaces at the start and end of text' do
      a = '<p> <br> </p><p><br></p><p>Henry<br><br></p><p><br></p><p>I</p><p><br></p><p>V<br><br><br></p><p>b</p><p><br></p><p> <br></p><p> <br></p>'
      b = '<p>Henry<br><br></p><p><br></p><p>I</p><p><br></p><p>V<br><br><br></p><p>b</p>'

      assert_equal b, subject.string_to_string(a)
    end

    it 'normalizes multiple &nbsp; whitespaces to a single one with sanitization disabled' do
      DataCycleCore.features[:string_sanitizer][:enabled] = false
      DataCycleCore::Feature['StringSanitizer'].reload
      a = '  Henry&nbsp;&nbsp;  V&nbsp;&nbsp;&nbsp;I         '
      b = "Henry\u00A0V\u00A0I" # Keep like this for better readability and understanding, that No-Break Space should remain

      assert_equal b, subject.string_to_string(a)
      assert_equal b.bytes, subject.string_to_string(a).bytes
    ensure
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload
    end
  end

  describe 'convert string to strings with html_sanitization enabled' do
    it 'normalizes multiple &nbsp; whitespaces to a single one  with html sanitization enabled' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload
      a = '  Henry&nbsp;&nbsp;  V&nbsp;&nbsp;&nbsp;I         '
      b = 'Henry&nbsp;V&nbsp;I'

      assert_equal b, subject.string_to_string(a)
      assert_equal b.bytes, subject.string_to_string(a).bytes
    end

    after do
      DataCycleCore.features[:string_sanitizer][:enabled] = false
      DataCycleCore::Feature['StringSanitizer'].reload
    end
  end

  describe 'convert number objects' do
    it 'converts string to float objects if no definition is present' do
      test_cases = ['3', '4.9', '5,7']
      test_cases.each do |test_case|
        converted_data = subject.convert_to_type('number', test_case)

        assert(converted_data.is_a?(Float))
        assert_equal(test_case.to_f, converted_data)
      end
    end
    it 'converts string to float objects if validation format is set to float' do
      definition = {
        'validations' => {
          'format' => 'float'
        }
      }
      test_cases = ['3', '4.9', '5,7']
      test_cases.each do |test_case|
        converted_data = subject.convert_to_type('number', test_case, definition)

        assert(converted_data.is_a?(Float))
        assert_equal(test_case.to_f, converted_data)
      end
    end
    it 'converts string to integer objects if validation format is set to integer' do
      definition = {
        'validations' => {
          'format' => 'integer'
        }
      }
      test_cases = ['3', '4.9', '5,7']
      test_cases.each do |test_case|
        converted_data = subject.convert_to_type('number', test_case, definition)

        assert(converted_data.is_a?(Integer))
        assert_equal(test_case.to_i, converted_data)
      end
    end
  end

  describe 'sanitize html strings ' do
    sanitization_html = <<~TEXT.squish
      <p>paragraph</p><p class="ql-align-center">paragraph center</p><p class="ql-align-right">paragraph right</p><p class="ql-align-justify">paragraph justify</p>
      <ul><li>unordered listitem 1</li><li>unordered listitem 2</li></ul>
      <ol><li>ordered listitem 1</li><li>ordered listitem 2</li></ol>
      <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p><h1>headline 1</h1><h2>headline 2</h2><h3>headline 3</h3><h4>headline4</h4><h5>headline5</h5><h6>headline6</h6><p>something<sub>sub</sub></p>
      <a href="#" onclick="alert('Test')" ;="">a tag with onclick event</a><p>something<sup>sup</sup></p><p>something<strong>strong</strong></p>
      <p>something<em>cursive</em></p><p>something<u>underlined</u></p><blockquote>blockquoted</blockquote><p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
      <p><a href="asdfasdf" rel="noopener noreferrer" target="_blank">external link</a></p>
      <p><span class="dc--contentlink dcjs-tooltip" data-href="#" data-dc-tooltip="dataCycle: reference" data-dc-tooltip-id="1">Internal Link</span></p><p>paragraph</p>
      <script>alert('alert from scripttag')</script>
    TEXT

    it 'sanitize html for data-size none' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = <<~TEXT.squish
        <p>paragraph</p><p>paragraph center</p><p>paragraph right</p><p>paragraph justify</p>
        unordered listitem 1unordered listitem 2
        ordered listitem 1ordered listitem 2
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p>headline 1headline 2headline 3headline4headline5headline6<p>somethingsub</p>
        a tag with onclick event<p>somethingsup</p><p>somethingstrong</p>
        <p>somethingcursive</p><p>somethingunderlined</p>blockquoted<p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p>external link</p>
        <p>Internal Link</p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT

      assert_equal expected, subject.sanitize_html_string(sanitization_html, 'none')
    end

    it 'sanitize html for data-size minimal' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = <<~TEXT.squish
        <p>paragraph</p><p>paragraph center</p><p>paragraph right</p><p>paragraph justify</p>
        unordered listitem 1unordered listitem 2
        ordered listitem 1ordered listitem 2
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p>headline 1headline 2headline 3headline4headline5headline6<p>somethingsub</p>
        a tag with onclick event<p>somethingsup</p><p>something<strong>strong</strong></p>
        <p>something<em>cursive</em></p><p>something<u>underlined</u></p>blockquoted<p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p>external link</p>
        <p>Internal Link</p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT

      assert_equal expected, subject.sanitize_html_string(sanitization_html, 'minimal')
    end

    it 'sanitize html for data-size basic' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = <<~TEXT.squish
        <p>paragraph</p><p>paragraph center</p><p>paragraph right</p><p>paragraph justify</p>
        unordered listitem 1unordered listitem 2
        ordered listitem 1ordered listitem 2
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p><h1>headline 1</h1><h2>headline 2</h2><h3>headline 3</h3><h4>headline4</h4>headline5headline6<p>something<sub>sub</sub></p>
        a tag with onclick event<p>something<sup>sup</sup></p><p>something<strong>strong</strong></p>
        <p>something<em>cursive</em></p><p>something<u>underlined</u></p>blockquoted<p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p>external link</p>
        <p>Internal Link</p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT

      assert_equal expected, subject.sanitize_html_string(sanitization_html, 'basic')
    end

    it 'sanitize html for data-size list' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = <<~TEXT.squish
        <p>paragraph</p><p>paragraph center</p><p>paragraph right</p><p>paragraph justify</p>
        <ul><li>unordered listitem 1</li><li>unordered listitem 2</li></ul>
        <ol><li>ordered listitem 1</li><li>ordered listitem 2</li></ol>
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p>headline 1headline 2headline 3headline4headline5headline6<p>somethingsub</p>
        a tag with onclick event<p>somethingsup</p><p>somethingstrong</p>
        <p>somethingcursive</p><p>somethingunderlined</p>blockquoted<p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p>external link</p>
        <p>Internal Link</p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT

      assert_equal expected, subject.sanitize_html_string(sanitization_html, 'list')
    end

    it 'sanitize html for data-size full' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = <<~TEXT.squish
        <p>paragraph</p><p class="ql-align-center">paragraph center</p><p class="ql-align-right">paragraph right</p><p class="ql-align-justify">paragraph justify</p>
        <ul><li>unordered listitem 1</li><li>unordered listitem 2</li></ul>
        <ol><li>ordered listitem 1</li><li>ordered listitem 2</li></ol>
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p><h1>headline 1</h1><h2>headline 2</h2><h3>headline 3</h3><h4>headline4</h4>headline5headline6<p>something<sub>sub</sub></p>
        <a href="#">a tag with onclick event</a><p>something<sup>sup</sup></p><p>something<strong>strong</strong></p>
        <p>something<em>cursive</em></p><p>something<u>underlined</u></p><blockquote>blockquoted</blockquote><p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p><a href="asdfasdf" rel="noopener noreferrer" target="_blank">external link</a></p>
        <p><span class="dc--contentlink dcjs-tooltip" data-href="#" data-dc-tooltip="dataCycle: reference" data-dc-tooltip-id="1">Internal Link</span></p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT
      assert_equal expected, subject.sanitize_html_string(sanitization_html, 'full')
    end

    # covers the table tags/attributes added to the full mode
    # (table, thead, tbody, tr, th, td, colspan, rowspan)
    table_html = <<~TEXT.squish
      <table><thead><tr><th></th><th>Erwachsene</th></tr></thead><tbody><tr><td colspan="2" rowspan="1">Tageskarte</td><td>€ 60,00</td></tr></tbody></table>
    TEXT

    it 'keeps table markup and cell attributes in full mode' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = '<table><thead><tr><th></th><th>Erwachsene</th></tr></thead><tbody><tr><td colspan="2" rowspan="1">Tageskarte</td><td>€ 60,00</td></tr></tbody></table>'

      assert_equal expected, subject.sanitize_html_string(table_html, 'full')
    end

    it 'strips table markup to text content in non-full modes' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      expected = 'ErwachseneTageskarte€ 60,00'

      ['none', 'minimal', 'basic', 'default'].each do |mode|
        assert_equal expected, subject.sanitize_html_string(table_html, mode)
      end
    end

    div_html = '<div class="additions"><p>Angebots- und Preisänderungen vorbehalten.</p></div>'

    it 'keeps div with class in full mode' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      assert_equal div_html, subject.sanitize_html_string(div_html, 'full')
    end

    it 'strips div to its content in non-full modes' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      ['none', 'minimal', 'basic', 'list', 'default'].each do |mode|
        assert_equal '<p>Angebots- und Preisänderungen vorbehalten.</p>', subject.sanitize_html_string(div_html, mode)
      end
    end

    placeholder_html = '<p>Hallo <span class="dc--placeholder" data-dc-placeholder="consent-youtube">Video</span> Ende</p>'

    it 'keeps the text editor placeholder attribute in full mode' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      assert_equal placeholder_html, subject.sanitize_html_string(placeholder_html, 'full')
    end

    it 'strips the placeholder markup to text content in non-full modes' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      ['none', 'minimal', 'basic', 'list', 'default'].each do |mode|
        assert_equal '<p>Hallo Video Ende</p>', subject.sanitize_html_string(placeholder_html, mode)
      end
    end

    it 'sanitize html without sanitization_mode falls back to the safe default mode' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      # an unsized field keeps basic inline formatting (DEFAULT_SANITIZATION_MODE)
      # instead of being stripped to plain text, while scripts/handlers are removed
      html_string = <<~TEXT.squish
        <p>paragraph</p><p>paragraph center</p><p>paragraph right</p><p>paragraph justify</p>
        unordered listitem 1unordered listitem 2
        ordered listitem 1ordered listitem 2
        <p>paragraph before multiple breaks</p><p><br></p><p><br></p><p><br></p>headline 1headline 2headline 3headline4headline5headline6<p>somethingsub</p>
        a tag with onclick event<p>somethingsup</p><p>something<strong>strong</strong></p>
        <p>something<em>cursive</em></p><p>something<u>underlined</u></p>blockquoted<p>some&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;blankspaces</p><p>some         blankspaces</p>
        <p>external link</p>
        <p>Internal Link</p><p>paragraph</p>
        alert('alert from scripttag')
      TEXT
      assert_equal html_string, subject.sanitize_html_string(sanitization_html)
    end

    it 'sanitize html for feature disabled' do
      DataCycleCore.features[:string_sanitizer][:enabled] = false
      DataCycleCore::Feature['StringSanitizer'].reload

      assert_equal sanitization_html, subject.sanitize_html_string(sanitization_html)
    end

    it 'strips script and event-handler XSS payloads while keeping safe formatting in the default mode' do
      DataCycleCore.features[:string_sanitizer][:enabled] = true
      DataCycleCore::Feature['StringSanitizer'].reload

      payload = '<p>hello <b>world</b></p><script>alert(1)</script><img src=x onerror=alert(1)><a href="javascript:alert(1)">x</a>'
      sanitized = subject.sanitize_html_string(payload, nil)

      assert_includes sanitized, '<p>hello <b>world</b></p>'
      # minitest/spec context (see top of file) does not provide Rails'
      # assert_not_includes, so the minitest-native refute_includes is required.
      # rubocop:disable Rails/RefuteMethods
      refute_includes sanitized, '<script'
      refute_includes sanitized, 'onerror'
      refute_includes sanitized, 'javascript:'
      refute_includes sanitized, '<img'
      # rubocop:enable Rails/RefuteMethods
    end

    after do
      DataCycleCore.features[:string_sanitizer][:enabled] = false
      DataCycleCore::Feature['StringSanitizer'].reload
    end
  end

  describe '.truncate_ignoring_blank_spaces' do
    limit = 5

    it 'truncates visible characters only, ignoring spaces' do
      input = 'a b  c   d e f g'
      text, count = subject.truncate_ignoring_blank_spaces(input, limit)

      assert_equal('a b  c   d e...', text)
      assert_equal(5, count)
    end

    it 'returns full string if visible characters are under limit' do
      input = 'ab c'
      text, count = subject.truncate_ignoring_blank_spaces(input, limit)

      assert_equal('ab c', text)
      assert_equal(3, count)
    end

    it 'removes trailing spaces before omission' do
      input = '   abc   def   '
      text, count = subject.truncate_ignoring_blank_spaces(input, limit)

      assert_equal('abc   de...', text)
      assert_equal(5, count)
    end
  end

  describe '.truncate_node' do
    limit = 5
    char_count = 0

    it 'truncates plain text node correctly without ignoring whitespace' do
      node = Nokogiri::HTML::DocumentFragment.parse('abc def').children.first
      result_node, count = subject.truncate_node(node, char_count, limit, ignore_whitespace: false)

      assert_equal('abc d...', result_node.text)
      assert_equal(5, count)
    end

    it 'truncates plain text node correctly' do
      node = Nokogiri::HTML::DocumentFragment.parse('abc defg').children.first
      result_node, count = subject.truncate_node(node, char_count, limit)

      assert_equal(5, count)
      assert_equal('abc de...', result_node.text)
    end

    it 'preserves html structure and truncates inner text' do
      node = Nokogiri::HTML::DocumentFragment.parse('<strong>abc def ghi</strong>').children.first
      result_node, count = subject.truncate_node(node, char_count, limit)

      assert_equal(5, count)
      assert_equal('strong', result_node.name)
      assert_equal('abc de...', result_node.text)
    end

    it 'returns nil when limit already exceeded' do
      node = Nokogiri::HTML::DocumentFragment.parse('extra').children.first
      result_node, count = subject.truncate_node(node, 10, limit)

      assert_equal('', result_node)
      assert_equal(10, count)
    end
  end

  describe '.truncate_html_preserving_structure' do
    it 'preserves structure and truncates visible content' do
      html = '<p>Hallo <strong>Welt!</strong> Das ist <em>ein Test</em>.</p>'
      limit = 10

      assert_equal('<p>Hallo <strong>Welt!...</strong></p>', subject.truncate_html_preserving_structure(html, limit))
    end

    it 'returns original html if under limit' do
      html = '<p>Hi!</p>'
      limit = 10

      assert_equal('<p>Hi!</p>', subject.truncate_html_preserving_structure(html, limit))
    end

    it 'truncates correctly with many spaces between words' do
      html = '<div>Hello     world</div>'
      limit = 6

      assert_equal('<div>Hello     w...</div>', subject.truncate_html_preserving_structure(html, limit))
    end
  end
end
