local sha1 = require('agent.schema.sha1')

local media = {}

local EXTENSIONS = {
  png = 'image/png',
  jpg = 'image/jpeg',
  jpeg = 'image/jpeg',
  gif = 'image/gif',
  webp = 'image/webp',
  svg = 'image/svg+xml',
  bmp = 'image/bmp',
  tif = 'image/tiff',
  tiff = 'image/tiff',
  ico = 'image/vnd.microsoft.icon',
  mp3 = 'audio/mpeg',
  wav = 'audio/x-wav',
  ogg = 'audio/ogg',
  flac = 'audio/flac',
  aac = 'audio/aac',
  mp4 = 'video/mp4',
  mpeg = 'video/mpeg',
  mov = 'video/quicktime',
  webm = 'video/webm',
  avi = 'video/x-msvideo',
  pdf = 'application/pdf',
  txt = 'text/plain',
  html = 'text/html',
  htm = 'text/html',
  css = 'text/css',
  csv = 'text/csv',
  md = 'text/markdown',
  json = 'application/json',
  xml = 'text/xml',
  rtf = 'application/rtf',
  zip = 'application/zip',
  doc = 'application/msword',
  docx = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls = 'application/vnd.ms-excel',
  xlsx = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  pptx = 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
}

local YOUTUBE_HOSTS = {
  ['youtu.be'] = true,
  ['youtube.com'] = true,
  ['www.youtube.com'] = true,
  ['m.youtube.com'] = true,
}

function media._extract_path(url)
  local rest = url:gsub('^%a[%w+.-]*:', ''):gsub('^//[^/]*', '')

  return (rest:gsub('[?#].*$', ''))
end

function media.guess(url)
  local extension = media._extract_path(url):match('%.([%w]+)$')

  return extension and EXTENSIONS[extension:lower()] or nil
end

function media.get_hostname(url)
  local host = url:match('^%a[%w+.-]*://([^/?#]*)')

  if not host then return nil end

  host = host:gsub('^.*@', ''):gsub(':%d*$', '')

  return host:lower()
end

function media.is_youtube(url)
  return YOUTUBE_HOSTS[media.get_hostname(url) or ''] == true
end

function media.build_identifier(source)
  return sha1.hash(source):sub(1, 6)
end

return media
