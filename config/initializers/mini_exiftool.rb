# frozen_string_literal: true

require 'mini_exiftool'
require 'exiftool_vendored'

MiniExiftool.command = ExiftoolVendored.path_to_exiftool
