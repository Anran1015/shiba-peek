// Rasterize at twice the atlas resolution before filtering the painted silhouettes.
const fs = require('node:fs/promises');
const path = require('node:path');
const sharp = require('sharp');

async function main(directory, width, height) {
    const files = (await fs.readdir(directory)).filter(name => name.endsWith('.svg')).sort();
    const first = await sharp(path.join(directory, files[0])).metadata();
    const density = Math.max(1, Math.round(72 * width * 2 / first.width));
    for (const name of files) {
        const source = path.join(directory, name);
        const raster = await sharp(source, { density }).ensureAlpha().raw()
            .toBuffer({ resolveWithObject: true });
        const { width: inputWidth, height: inputHeight, channels } = raster.info;
        if (inputWidth !== width * 2 || inputHeight !== height * 2) {
            throw new Error('Unexpected SVG dimensions: ' + name);
        }
        await sharp(raster.data, { raw: { width: inputWidth, height: inputHeight, channels } })
            .resize(width, height, { kernel: 'lanczos3' }).png()
            .toFile(path.join(directory, path.basename(name, '.svg') + '.png'));
    }
}

const [directory, width, height] = process.argv.slice(2);
main(directory, Number(width), Number(height)).catch(error => {
    console.error(error);
    process.exitCode = 1;
});
