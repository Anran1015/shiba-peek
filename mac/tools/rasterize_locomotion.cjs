// Render the archived SVG masks, filters and gradients with the same canvas path as the pose rig.
const fs = require('node:fs/promises');
const path = require('node:path');
const { chromium } = require('playwright');

async function main(directory) {
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_EXECUTABLE || undefined });
    try {
        const page = await browser.newPage();
        for (const [file, width, height] of JSON.parse(await fs.readFile(path.join(directory, 'jobs.json'), 'utf8'))) {
            const svg = await fs.readFile(path.join(directory, file + '.svg'));
            const png = await page.evaluate(async ({ data, width, height }) => {
                const image = new Image();
                image.src = 'data:image/svg+xml;base64,' + data;
                await image.decode();
                const canvas = document.createElement('canvas');
                canvas.width = width;
                canvas.height = height;
                canvas.getContext('2d').drawImage(image, 0, 0, width, height);
                return canvas.toDataURL('image/png').split(',')[1];
            }, { data: svg.toString('base64'), width, height });
            await fs.writeFile(path.join(directory, file + '.png'), Buffer.from(png, 'base64'));
        }
    } finally {
        await browser.close();
    }
}

main(process.argv[2]).catch(error => { console.error(error); process.exitCode = 1; });
