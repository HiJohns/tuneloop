import { Image } from 'antd';

// #3874: inline SVG placeholder so a 404 image never renders as a browser
// broken-image icon even when the backend has not flagged file_exists yet.
export const BROKEN_IMAGE_DATA_URI = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(
  '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="60" viewBox="0 0 60 60">' +
  '<rect width="60" height="60" fill="#f5f5f5"/>' +
  '<path d="M14 42l10-12 8 9 5-6 9 9H14z" fill="#d9d9d9"/>' +
  '<circle cx="21" cy="21" r="4" fill="#d9d9d9"/>' +
  '</svg>'
)}`;

export default function BannerThumbnail({ url, fileExists }) {
  if (!url) return <span>-</span>;
  if (fileExists === false) {
    return (
      <div style={{ display: 'inline-flex', flexDirection: 'column', gap: 4 }}>
        <div
          data-testid="banner-thumb-missing"
          style={{
            width: 60,
            height: 60,
            backgroundColor: '#f5f5f5',
            border: '1px dashed #d9d9d9',
            borderRadius: 4,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            color: '#8c8c8c',
            fontSize: 12,
          }}
        >
          图片缺失
        </div>
        <span data-testid="banner-thumb-missing-hint" style={{ color: '#ff4d4f', fontSize: 12 }}>
          图片文件缺失
        </span>
      </div>
    );
  }
  return (
    <Image
      src={url}
      width={60}
      height={60}
      style={{ objectFit: 'cover', borderRadius: 4 }}
      fallback={BROKEN_IMAGE_DATA_URI}
    />
  );
}
