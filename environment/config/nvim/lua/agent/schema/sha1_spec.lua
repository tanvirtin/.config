local sha1 = require('agent.schema.sha1')

local eq = assert.are.same

describe('agent.schema.sha1:', function()
  it('matches the published digests', function()
    eq('da39a3ee5e6b4b0d3255bfef95601890afd80709', sha1.hash(''))
    eq('a9993e364706816aba3e25717850c26c9cd0d89d', sha1.hash('abc'))
    eq(
      '84983e441c3bd26ebaae4aa1f95129e5e54670f1',
      sha1.hash('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')
    )
  end)
end)
