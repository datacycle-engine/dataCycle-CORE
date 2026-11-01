# frozen_string_literal: true

require 'test_helper'
require 'vips'

module DataCycleCore
  class LibvipsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    setup do
      skip 'libvips worker threads are counted from /proc, which this host does not have' unless File.directory?('/proc/self/task')
    end

    def render_thumbnail
      Vips::Image.gaussnoise(2000, 2000).cast(:uchar).thumbnail_image(300).write_to_buffer('.jpg')
    end

    # Forked among the workers the first render leaves idling, the child would wait forever for one of
    # them. config/initializers/monkey/libvips_fork_extension.rb holds the fork until they are gone,
    # up to 15.5 s, which is most of what this test takes.
    test 'a child forked right after a pixel operation can run libvips' do
      render_thumbnail

      assert_predicate DataCycleCore::Libvips.worker_threads, :positive?

      pid, read = fork_with_pipe { |write| write.write(render_thumbnail.bytesize.to_s) }

      assert read.wait_readable(60), 'the child hung in libvips'
      assert_predicate read.read.to_i, :positive?
    ensure
      read&.close
      if pid
        Process.kill('KILL', pid)
        Process.waitpid(pid)
      end
    end
  end
end
